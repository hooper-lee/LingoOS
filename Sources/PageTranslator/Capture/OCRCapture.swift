import Foundation
import AppKit
import Vision
import CoreGraphics
import ImageIO

/// Last-resort capture path: screenshot the front window and OCR it with the Vision framework.
///
/// Works even when an app exposes neither a scripting interface nor a useful AX tree
/// (canvas-rendered pages, remote desktops, images, games).
struct OCRCapture: Sendable {

    /// Languages handed to `VNRecognizeTextRequest`. Order matters: Vision prefers earlier entries.
    private static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

    func capture(maxBlocks: Int, region: CGRect? = nil, smartUnwrap: Bool = true) async throws -> CapturedPage {
        let app = AppleScriptRunner.frontmostApp()
        let appName = app?.localizedName ?? "屏幕"
        let bundleID = app?.bundleIdentifier ?? ""

        // Prefer the front window's rect; when it lives on another Space (or cannot be
        // resolved), fall back to the visible area of the display under the cursor so OCR
        // always has *something* that matches what the user sees.
        var rect = region ?? AccessibilityCapture.frontWindowRect()
        if rect == nil || rect!.width < 20 || rect!.height < 20 || !Self.isOnCurrentSpace(rect!) {
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
                ?? NSScreen.main
            if let frame = screen?.visibleFrame {
                rect = CGRect(x: frame.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY, width: frame.width, height: frame.height)
            }
        }
        guard let rect, rect.width > 20, rect.height > 20 else {
            throw CaptureError.providerUnavailable("找不到可截屏的区域。")
        }

        let lines = try await Self.captureLines(region: rect)
        let paragraphs = Self.mergeLines(lines, smartUnwrap: smartUnwrap, minimumLength: region == nil ? 2 : 1)

        guard !paragraphs.isEmpty else {
            throw CaptureError.emptyContent(appName)
        }

        let capped = Array(paragraphs.prefix(maxBlocks))
        var blocks: [CapturedBlock] = []
        blocks.reserveCapacity(capped.count)
        for (i, t) in capped.enumerated() { blocks.append(CapturedBlock(id: i, text: t)) }

        return CapturedPage(
            kind: .ocr,
            appName: appName,
            appBundleID: bundleID,
            title: "\(appName)（屏幕文字）",
            blocks: blocks,
            truncatedTotal: max(0, paragraphs.count - capped.count),
            partial: true
        )
    }

    static func captureLines(region rect: CGRect) async throws -> [OCRLine] {
        guard Permissions.screenRecordingGranted else {
            Permissions.requestScreenRecording()
            throw CaptureError.permissionMissing("""
            需要「屏幕录制」权限才能对窗口截图做 OCR。
            已在系统设置中打开对应面板，勾选 LingoOS 后重新启动本 App。
            """)
        }

        let imagePath = FileManager.default.temporaryDirectory
            .appendingPathComponent("pt-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: imagePath) }

        try await Self.screencapture(rect: rect, to: imagePath)

        guard let image = Self.loadCGImage(at: imagePath) else {
            throw CaptureError.providerUnavailable("截图读取失败。")
        }

        return try await Self.ocr(image)
    }

    /// Positioned OCR fallback for the global overlay. Coordinates use Quartz points.
    static func positionedLines(rect: CGRect) async throws -> [(String, CGRect)] {
        guard Permissions.screenRecordingGranted else { throw CaptureError.permissionMissing("需要屏幕录制权限以使用 OCR 兼容模式。") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lingo-overlay-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try await screencapture(rect: rect, to: url)
        guard let image = loadCGImage(at: url) else { return [] }
        return try await positionedLines(image: image, rect: rect)
    }

    static func positionedLines(image: CGImage, rect: CGRect) async throws -> [(String, CGRect)] {
        return try await ocr(image).map { line in
            (line.text, CGRect(x: rect.minX + line.frame.minX * rect.width,
                y: rect.minY + line.frame.minY * rect.height,
                width: line.frame.width * rect.width, height: line.frame.height * rect.height))
        }
    }

    /// Text-only OCR for file importers such as scanned PDFs. This avoids screen capture and
    /// does not require Screen Recording permission when the caller already owns the image.
    static func recognizedParagraphs(image: CGImage) async throws -> [String] {
        mergeIntoParagraphs(try await ocr(image))
    }

    /// Captures a selected Quartz region as an API-ready JPEG attachment. The temporary PNG is
    /// deleted immediately after it is decoded and resized.
    static func conversationAttachment(rect: CGRect, name: String = "屏幕截图.jpg") async throws -> ExplanationAttachment {
        guard Permissions.screenRecordingGranted else {
            Permissions.requestScreenRecording()
            throw CaptureError.permissionMissing("需要“屏幕录制”权限才能把截图加入解释。授权后请重新截图。")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lingo-chat-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try await screencapture(rect: rect, to: url)
        return try ExplanationAttachment.image(at: url, displayName: name)
    }

    private static func isOnCurrentSpace(_ rect: CGRect) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return false }
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary else { continue }
            var r = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(dict, &r) else { continue }
            let intersection = r.intersection(rect)
            if intersection.width > 40, intersection.height > 40 { return true }
        }
        return false
    }

    // MARK: - Screenshot

    private static func screencapture(rect: CGRect, to url: URL) async throws {
        let x = Int(rect.minX.rounded())
        let y = Int(rect.minY.rounded())
        let w = Int(rect.width.rounded())
        let h = Int(rect.height.rounded())
        let region = "\(x),\(y),\(w),\(h)"

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                // -x silent, -o no shadow, -R region
                task.arguments = ["-x", "-o", "-R", region, url.path]
                do {
                    try task.run()
                    // Hard cap: a wedged/overlapping screencapture must never hang a run
                    // (rapid re-triggers previously left one instance blocking the next).
                    let deadline = DispatchTime.now() + .seconds(20)
                    while task.isRunning {
                        if DispatchTime.now() > deadline {
                            task.terminate()
                            break
                        }
                        Thread.sleep(forTimeInterval: 0.1)
                    }
                    if task.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path) {
                        cont.resume()
                    } else {
                        cont.resume(throwing: CaptureError.providerUnavailable(
                            "screencapture 失败（退出码 \(task.terminationStatus)）。请确认已授予「屏幕录制」权限。"))
                    }
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private static func loadCGImage(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: - OCR

    struct OCRLine: Sendable {
        /// Normalised rect converted to top-left origin so that sorting reads naturally.
        var frame: CGRect
        var text: String
        var confidence: Float
    }

    private static func ocr(_ image: CGImage) async throws -> [OCRLine] {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[OCRLine], Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = true
                    request.recognitionLanguages = recognitionLanguages

                    let handler = VNImageRequestHandler(cgImage: image, options: [:])
                    try handler.perform([request])

                    var lines: [OCRLine] = []
                    for observation in request.results ?? [] {
                        guard let candidate = observation.topCandidates(1).first,
                              candidate.confidence >= 0.25 else { continue }
                        let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard text.count >= 1 else { continue }
                        // Vision uses a bottom-left origin; flip to top-left.
                        let box = observation.boundingBox
                        let flipped = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                        lines.append(OCRLine(frame: flipped, text: text, confidence: candidate.confidence))
                    }
                    lines.sort { lhs, rhs in
                        if abs(lhs.frame.minY - rhs.frame.minY) > 0.004 { return lhs.frame.minY < rhs.frame.minY }
                        return lhs.frame.minX < rhs.frame.minX
                    }
                    cont.resume(returning: lines)
                } catch {
                    cont.resume(throwing: CaptureError.providerUnavailable("OCR 失败：\(error.localizedDescription)"))
                }
            }
        }
    }

    static func mergeLines(_ lines: [OCRLine], smartUnwrap: Bool, minimumLength: Int = 1) -> [String] {
        guard !lines.isEmpty else { return [] }
        guard smartUnwrap else {
            return sortReadingOrder(lines, detectColumns: false)
                .map { $0.text.replacingOccurrences(of: "\u{00a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= minimumLength }
        }
        return mergeIntoParagraphs(sortReadingOrder(lines, detectColumns: true), minimumLength: minimumLength)
    }

    private static func sortReadingOrder(_ lines: [OCRLine], detectColumns: Bool) -> [OCRLine] {
        let baseCompare: (OCRLine, OCRLine) -> Bool = { lhs, rhs in
            if abs(lhs.frame.minY - rhs.frame.minY) > 0.004 { return lhs.frame.minY < rhs.frame.minY }
            return lhs.frame.minX < rhs.frame.minX
        }
        guard detectColumns, lines.count >= 4 else {
            return lines.sorted(by: baseCompare)
        }
        let left = lines.filter { $0.frame.maxX <= 0.49 }
        let right = lines.filter { $0.frame.minX >= 0.51 }
        let spanningCount = lines.count - left.count - right.count
        if left.count >= 2, right.count >= 2, Double(spanningCount) / Double(lines.count) < 0.2 {
            let middle = lines.filter { !($0.frame.maxX <= 0.49) && !($0.frame.minX >= 0.51) }
            let leftMinY = left.map(\.frame.minY).min() ?? 0
            let header = middle.filter { $0.frame.minY < leftMinY - 0.005 }.sorted(by: baseCompare)
            let footer = middle.filter { $0.frame.minY >= leftMinY - 0.005 }.sorted(by: baseCompare)
            return header + left.sorted(by: baseCompare) + right.sorted(by: baseCompare) + footer
        }
        return lines.sorted(by: baseCompare)
    }

    /// Joins wrapped lines back into paragraphs using vertical gap, indent, punctuation, and hyphen de-wrapping.
    private static func mergeIntoParagraphs(_ lines: [OCRLine], minimumLength: Int = 2) -> [String] {
        guard !lines.isEmpty else { return [] }

        let medianHeight = { () -> CGFloat in
            let heights = lines.map(\.frame.height).sorted()
            return heights[heights.count / 2]
        }()
        let gapThreshold = max(medianHeight * 0.9, 0.006)

        struct Group {
            var last: OCRLine
            var maxWidth: CGFloat
            var text: String
        }

        var groups: [Group] = []
        for line in lines {
            if var current = groups.last {
                let verticalGap = line.frame.minY - current.last.frame.maxY
                let horizontalOverlap = !(line.frame.maxX < current.last.frame.minX - 0.02
                                          || line.frame.minX > current.last.frame.maxX + 0.02)
                let similarIndent = abs(line.frame.minX - current.last.frame.minX) < medianHeight * 6
                let shortTerminalEnd = Self.endsWithTerminalPunctuation(current.last.text)
                    && current.last.frame.width < current.maxWidth * 0.72
                if verticalGap >= -medianHeight * 0.3, verticalGap < gapThreshold,
                   (horizontalOverlap || similarIndent),
                   !Self.looksLikeHeading(current.last.text),
                   !Self.startsWithListMarker(line.text),
                   !shortTerminalEnd {
                    current.text = Self.appendWrappedLine(current.text, next: line.text)
                    current.last = line
                    current.maxWidth = max(current.maxWidth, line.frame.width)
                    groups[groups.count - 1] = current
                    continue
                }
            }
            groups.append(Group(last: line, maxWidth: line.frame.width, text: line.text))
        }

        return groups.map { group in
            group.text
                .replacingOccurrences(of: "\u{00a0}", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { $0.count >= minimumLength }
    }

    private static func appendWrappedLine(_ current: String, next: String) -> String {
        let trimmedNext = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNext.isEmpty else { return current }
        if current.hasSuffix("-"), !current.hasSuffix("--"),
           let prefixScalar = current.dropLast().last?.unicodeScalars.first,
           CharacterSet.letters.contains(prefixScalar),
           prefixScalar.isASCII,
           let nextScalar = trimmedNext.first?.unicodeScalars.first,
           CharacterSet.lowercaseLetters.contains(nextScalar) {
            return String(current.dropLast()) + trimmedNext
        }
        let separator = Self.needsSpaceBetween(current, trimmedNext) ? " " : ""
        return current + separator + trimmedNext
    }

    private static func startsWithListMarker(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("• ") || trimmed.hasPrefix("· ") || trimmed.hasPrefix("- ")
            || trimmed.hasPrefix("* ") || trimmed.hasPrefix("— ") {
            return true
        }
        return trimmed.range(of: #"^(?:\(?\d{1,3}[\.\)、\)]\s+)"#, options: .regularExpression) != nil
    }

    private static func endsWithTerminalPunctuation(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".!?。！？".contains(last)
    }

    private static func looksLikeHeading(_ text: String) -> Bool {
        text.count <= 40 && text.hasSuffix(":") || text.hasSuffix("：")
    }

    /// CJK text needs no space between lines; latin text does.
    private static func needsSpaceBetween(_ left: String, _ right: String) -> Bool {
        guard let l = left.last, let r = right.first else { return false }
        return !Self.isCJK(l) && !Self.isCJK(r)
    }

    private static func isCJK(_ scalar: Character) -> Bool {
        guard let value = scalar.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(value)      // CJK Unified Ideographs
            || (0x3040...0x30FF).contains(value)      // Hiragana / Katakana
            || (0xAC00...0xD7AF).contains(value)      // Hangul
            || (0x3000...0x303F).contains(value)      // CJK punctuation
            || (0xFF00...0xFFEF).contains(value)      // Fullwidth forms
    }
}
