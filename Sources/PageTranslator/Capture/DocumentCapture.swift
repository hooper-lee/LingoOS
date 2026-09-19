import Foundation
import AppKit
import PDFKit

/// Reads the *document file itself* for Office-family apps (WPS, Microsoft Office, iWork,
/// Preview/PDF, TextEdit…). OCR of a rendered spreadsheet/doc is lossy; parsing the file gives
/// the real text, in order, with paragraph structure.
///
/// Path resolution order:
///   1. `kAXDocumentAttribute` on the front window (document-based apps expose it)
///   2. the window title's filename, located via Spotlight (`mdfind -name`)
enum DocumentCapture: Sendable {

    static let supportedExtensions = ["docx", "pptx", "xlsx", "pdf", "txt", "md", "rtf"]

    /// Apps where the document path route is worth trying first.
    static let officeBundleIDs: Set<String> = [
        "com.kingsoft.wpsoffice.mac",
        "com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint",
        "com.apple.iWork.Pages", "com.apple.iWork.Numbers", "com.apple.iWork.Keynote",
        "com.apple.TextEdit", "com.apple.Preview",
    ]

    // MARK: - Entry

    @MainActor static func capture(frontAppName: String,
                        frontBundleID: String,
                        maxBlocks: Int) async throws -> CapturedPage? {
        guard let path = await resolvePath(frontBundleID: frontBundleID) else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { return nil }

        let blocks: [String]
        do {
            blocks = try extractBlocks(path: path, ext: ext, maxBlocks: maxBlocks)
        } catch {
            Log.warn("document parse failed for \(path): \(error.localizedDescription)")
            return nil
        }
        guard !blocks.isEmpty else { return nil }

        var capped = blocks
        if capped.count > maxBlocks { capped = Array(capped.prefix(maxBlocks)) }

        var page = CapturedPage(
            kind: .document,
            appName: frontAppName,
            appBundleID: frontBundleID,
            title: (path as NSString).lastPathComponent,
            url: path,
            blocks: capped.enumerated().map { CapturedBlock(id: $0.offset, text: $0.element) },
            truncatedTotal: max(0, blocks.count - capped.count)
        )
        page.warning = "已直接读取文档文件：\((path as NSString).lastPathComponent)（比 OCR 更准确）"
        return page
    }

    // MARK: - Path resolution

    @MainActor static func resolvePath(frontBundleID: String) async -> String? {
        // 1) AXDocument
        if let viaAX = axDocumentPath(frontBundleID: frontBundleID),
           FileManager.default.fileExists(atPath: viaAX) {
            return viaAX
        }
        // 2) window title filename -> Spotlight
        guard let title = frontWindowTitle(frontBundleID),
              let filename = filenameFromTitle(title) else { return nil }
        return await mdfind(filename: filename)
    }

    private static func focusedWindow(_ bundleID: String) -> AXUIElement? {
        guard Permissions.accessibilityGranted,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: AnyObject?
            if AXUIElementCopyAttributeValue(ax, attribute as CFString, &value) == .success,
               let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
                return unsafeBitCast(value, to: AXUIElement.self)
            }
        }
        return nil
    }
    static func focusedWindowTitle(_ bundleID: String) -> String? {
        guard let window = focusedWindow(bundleID) else { return nil }
        var title: AnyObject?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        guard let text = title as? String, !text.isEmpty else { return nil }
        return text
    }
    private static func axDocumentPath(frontBundleID: String) -> String? {
        guard let window = focusedWindow(frontBundleID) else { return nil }
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &value) == .success,
              let raw = value as? String, !raw.isEmpty else { return nil }
        return raw.hasPrefix("file:") ? URL(string: raw)?.path : raw
    }

    static func frontWindowTitle(_ bundleID: String) -> String? {
        if let title = focusedWindowTitle(bundleID) { return title }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        else { return nil }
        let pid = app.processIdentifier
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner == pid else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let title = info[kCGWindowName as String] as? String, !title.isEmpty else { continue }
            return title
        }
        return nil
    }

    /// "报告.docx - WPS Office" / "报告.docx — Microsoft Word" / "报告.docx" -> "报告.docx"
    static func filenameFromTitle(_ title: String) -> String? {
        for ext in supportedExtensions {
            guard let range = title.range(of: ".\(ext)", options: .caseInsensitive) else { continue }
            // Take everything up to and including the extension, then strip a leading app suffix.
            let upTo = title[..<range.upperBound]
            var name = String(upTo)
            // Window titles sometimes prefix the app: "WPS Office - 报告.docx"
            if let dash = name.range(of: " - ", options: .backwards),
               dash.lowerBound > name.startIndex,
               name.distance(from: name.startIndex, to: dash.upperBound) < name.count {
                let candidate = String(name[dash.upperBound...])
                if candidate.contains(".\(ext)") { name = candidate }
            }
            return name.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static var lastMdfindDebug = ""

    /// Locates a file by exact name: Spotlight first (in-process), then a shallow scan of the
    /// usual user folders. (`mdfind` as a child process returns nothing when spawned from a GUI
    /// app — the Spotlight daemon refuses it — so we avoid it entirely.)
    @MainActor private static func mdfind(filename: String) async -> String? {
        let candidates = await spotlight(filename: filename)
        if !candidates.isEmpty { return uniquePath(candidates) }
        return await Task.detached(priority: .userInitiated) { filesystemScan(filename: filename) }.value
    }

    @MainActor private static func spotlight(filename: String) async -> [String] {
        await withCheckedContinuation { continuation in
            let query = NSMetadataQuery()
            query.predicate = NSPredicate(format: "%K ==[c] %@", NSMetadataItemFSNameKey, filename)
            query.searchScopes = [NSMetadataQueryUserHomeScope]
            var observer: NSObjectProtocol?
            var completed = false
            func finish(_ paths: [String]) {
                guard !completed else { return }; completed = true
                if let observer { NotificationCenter.default.removeObserver(observer) }
                query.stop()
                continuation.resume(returning: paths)
            }
            observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
                MainActor.assumeIsolated {
                    finish(query.results.compactMap { ($0 as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String })
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish([]) }
            if !query.start() { finish([]) }
        }
    }
    static func uniquePath(_ paths: [String]) -> String? {
        let paths = Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path })
        return paths.count == 1 ? paths.first : nil
    }

    private static func filesystemScan(filename: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = [
            home + "/Downloads", home + "/Documents", home + "/Desktop",
            home + "/Library/Mobile Documents/com~apple~CloudDocs",
            home + "/Library/Mobile Documents",
        ]
        let manager = FileManager.default
        var matches: [String] = []
        for root in roots {
            guard let enumerator = manager.enumerator(atPath: root) else { continue }
            var depthGuard = 0
            while let element = enumerator.nextObject() as? String, depthGuard < 200_000 {
                depthGuard += 1
                if (element as NSString).lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame {
                    matches.append(root + "/" + element)
                    if Set(matches).count > 1 { return nil }
                }
            }
        }
        return uniquePath(matches)
    }

    // MARK: - Content extraction

    static func extractBlocks(path: String, ext: String, maxBlocks: Int) throws -> [String] {
        switch ext {
        case "docx": return try docxBlocks(path: path, maxBlocks: maxBlocks)
        case "pptx": return try pptxBlocks(path: path, maxBlocks: maxBlocks)
        case "xlsx": return try xlsxBlocks(path: path, maxBlocks: maxBlocks)
        case "pdf":  return pdfBlocks(path: path, maxBlocks: maxBlocks)
        case "rtf":
            let data = FileManager.default.contents(atPath: path) ?? Data()
            var attributes: NSDictionary?
            guard let attributed = try? NSAttributedString(rtf: data, documentAttributes: &attributes) else { return [] }
            return splitLines(attributed.string, maxBlocks: maxBlocks)
        default:
            var text: String? = try? String(contentsOfFile: path, encoding: .utf8)
            if text == nil {
                text = try? String(contentsOfFile: path, encoding: .utf16)
            }
            guard let text else { return [] }
            return splitLines(text, maxBlocks: maxBlocks)
        }
    }

    private static func splitLines(_ text: String, maxBlocks: Int) -> [String] {
        var out: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = String(rawLine)
            line = line.replacingOccurrences(of: "\u{00a0}", with: " ")
            line = line.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)
            if line.count >= 2 {
                out.append(line)
                if out.count >= maxBlocks { break }
            }
        }
        return out
    }

    /// Runs `unzip -p <archive> <member>` and returns stdout.
    private static func unzipMember(_ path: String, _ member: String) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = ["-p", path, member]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw CaptureError.providerUnavailable("读取文档内容失败（\(member)）")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func listMembers(_ path: String, prefix: String) throws -> [String] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = ["-l", path]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        var members: [String] = []
        for line in out.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " })
            guard let last = parts.last, last.hasPrefix(prefix) else { continue }
            members.append(String(last))
        }
        return members
    }

    private static func unescapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
         .replacingOccurrences(of: "&gt;", with: ">")
         .replacingOccurrences(of: "&quot;", with: "\"")
         .replacingOccurrences(of: "&apos;", with: "'")
         .replacingOccurrences(of: "&#10;", with: "\n")
         .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Collects the text of every `<tag …>…</tag>` run, in order.
    static func texts(in xml: String, tag: String) -> [String] {
        var out: [String] = []
        var searchStart = xml.startIndex
        let open = "<\(tag)"
        let close = "</\(tag)>"
        while let openRange = xml.range(of: open, range: searchStart..<xml.endIndex) {
            guard let tagEnd = xml.range(of: ">", range: openRange.upperBound..<xml.endIndex) else { break }
            let next = xml[openRange.upperBound]
            guard next == ">" || next == " " || next == "\n" || next == "/" else { searchStart = openRange.upperBound; continue }
            // Self-closing <w:t/> carries no text.
            if xml[xml.index(before: tagEnd.lowerBound)] == "/" {
                searchStart = tagEnd.upperBound
                continue
            }
            guard let closeRange = xml.range(of: close, range: tagEnd.upperBound..<xml.endIndex) else { break }
            let inner = String(xml[tagEnd.upperBound..<closeRange.lowerBound])
            if !inner.isEmpty { out.append(unescapeXML(inner)) }
            searchStart = closeRange.upperBound
        }
        return out
    }

    private static func docxBlocks(path: String, maxBlocks: Int) throws -> [String] {
        let xml = try unzipMember(path, "word/document.xml")
        var blocks: [String] = []
        // Paragraphs are <w:p …>…</w:p>; runs inside are <w:t>.
        var searchStart = xml.startIndex
        while let openRange = xml.range(of: "<w:p", range: searchStart..<xml.endIndex),
              blocks.count < maxBlocks {
            guard let tagEnd = xml.range(of: ">", range: openRange.upperBound..<xml.endIndex) else { break }
            guard let closeRange = xml.range(of: "</w:p>", range: tagEnd.upperBound..<xml.endIndex) else { break }
            let paragraphXML = String(xml[tagEnd.upperBound..<closeRange.lowerBound])
            let line = texts(in: paragraphXML, tag: "w:t").joined()
                .trimmingCharacters(in: .whitespaces)
            if line.count >= 2 { blocks.append(line) }
            searchStart = closeRange.upperBound
        }
        return blocks
    }

    private static func pptxBlocks(path: String, maxBlocks: Int) throws -> [String] {
        let members = try listMembers(path, prefix: "ppt/slides/slide")
            .filter { $0.hasSuffix(".xml") }
            .sorted { lhs, rhs in
                let n = { (s: String) -> Int in
                    Int(s.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()) ?? 0
                }
                return n(lhs) < n(rhs)
            }
        var blocks: [String] = []
        for member in members where blocks.count < maxBlocks {
            let xml = try unzipMember(path, member)
            for paragraph in xml.components(separatedBy: "</a:p>") where blocks.count < maxBlocks {
                let line = texts(in: paragraph, tag: "a:t").joined()
                    .trimmingCharacters(in: .whitespaces)
                if line.count >= 2 { blocks.append(line) }
            }
        }
        return blocks
    }

    private static func xlsxBlocks(path: String, maxBlocks: Int) throws -> [String] {
        let sharedXML = (try? unzipMember(path, "xl/sharedStrings.xml")) ?? ""
        let shared = texts(in: sharedXML, tag: "t")

        let members = try listMembers(path, prefix: "xl/worksheets/sheet")
            .filter { $0.hasSuffix(".xml") }
            .sorted()
        var blocks: [String] = []
        for member in members where blocks.count < maxBlocks {
            let xml = try unzipMember(path, member)
            for row in xml.components(separatedBy: "</row>") where blocks.count < maxBlocks {
                var cells: [String] = []
                for cell in row.components(separatedBy: "<c ") {
                    guard cell.contains("<v>") else { continue }
                    let isShared = cell.contains("t=\"s\"")
                    guard let valueStart = cell.range(of: "<v>"),
                          let valueEnd = cell.range(of: "</v>", range: valueStart.upperBound..<cell.endIndex)
                    else { continue }
                    let raw = String(cell[valueStart.upperBound..<valueEnd.lowerBound])
                    if isShared, let index = Int(raw), index >= 0, index < shared.count {
                        cells.append(shared[index])
                    } else if !isShared {
                        cells.append(raw)
                    }
                }
                let line = cells.joined(separator: "\t").trimmingCharacters(in: .whitespaces)
                if line.count >= 2 { blocks.append(line) }
            }
        }
        return blocks
    }

    private static func pdfBlocks(path: String, maxBlocks: Int) -> [String] {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else { return [] }
        var blocks: [String] = []
        let pageCount = min(document.pageCount, 200)
        for index in 0..<pageCount where blocks.count < maxBlocks {
            guard let text = document.page(at: index)?.string else { continue }
            for line in text.split(whereSeparator: \.isNewline) where blocks.count < maxBlocks {
                let cleaned = line.trimmingCharacters(in: .whitespaces)
                if cleaned.count >= 2 { blocks.append(cleaned) }
            }
        }
        return blocks
    }
}
