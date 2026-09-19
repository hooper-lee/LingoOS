import AppKit
import ScreenCaptureKit

/// One visible document viewport. Screen coordinates use Quartz points throughout.
struct OfficeReadBlock: Identifiable, Equatable {
    let id: Int
    var source: String
    var rect: CGRect
    var lines: [CGRect]
    var translation: String?
}

enum OfficePageLayout: Equatable {
    case document
    case spreadsheet
}

struct OfficePageSnapshot {
    let viewport: CGRect
    let blocks: [OfficeReadBlock]
    let layout: OfficePageLayout
}

enum OfficePageCapture {
    /// Capture only the bound host window; our floating controls and translations are excluded.
    @MainActor static func capture(_ document: OfficeDocumentIdentity) async throws -> OfficePageSnapshot {
        guard Permissions.screenRecordingGranted, document.matchesCurrent(), let frame = document.quartzFrame else {
            throw CaptureError.providerUnavailable("当前文档不可读取，请检查屏幕录制权限或重新打开文档翻译。")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let matches = content.windows.filter {
            $0.owningApplication?.processID == document.app.processIdentifier &&
            abs($0.frame.minX - frame.minX) < 3 && abs($0.frame.minY - frame.minY) < 3 &&
            abs($0.frame.width - frame.width) < 3 && abs($0.frame.height - frame.height) < 3
        }
        guard matches.count == 1, let window = matches.first, document.matchesCurrent() else {
            throw CaptureError.providerUnavailable("文档窗口已变化，请重试。")
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(frame.width * 2); config.height = Int(frame.height * 2)
        config.showsCursor = false; config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        guard document.matchesCurrent() else { throw CancellationError() }
        let layout: OfficePageLayout = ["xlsx", "xls"].contains(document.fileExtension) ? .spreadsheet : .document
        return try await Task.detached(priority: .userInitiated) {
            let local = paperRect(image: image, size: frame.size)
            let sx = CGFloat(image.width) / frame.width, sy = CGFloat(image.height) / frame.height
            let pixels = CGRect(x: local.minX * sx, y: local.minY * sy, width: local.width * sx, height: local.height * sy).integral
            guard let cropped = image.cropping(to: pixels) else { throw CaptureError.providerUnavailable("当前页区域不可读取。") }
            let viewport = CGRect(x: frame.minX + pixels.minX / sx, y: frame.minY + pixels.minY / sy, width: pixels.width / sx, height: pixels.height / sy)
            let lines = try await OCRCapture.positionedLines(image: cropped, rect: viewport)
            return OfficePageSnapshot(viewport: viewport, blocks: group(lines: lines), layout: layout)
        }.value
    }

    /// Find the main light paper canvas, excluding the ribbon and WPS's side panels.
    /// When a dark/custom canvas cannot be located, use the editor's visible interior.
    static func paperRect(image: CGImage, size: CGSize) -> CGRect {
        let w = max(1, Int(size.width)), h = max(1, Int(size.height))
        let fallback = CGRect(x: 16, y: min(140, size.height * 0.28), width: max(40, size.width - 40), height: max(40, size.height - min(140, size.height * 0.28) - 28))
        guard h > 240, w > 300 else { return fallback }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallback }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func white(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return pixels[i] > 246 && pixels[i + 1] > 246 && pixels[i + 2] > 246
        }
        // Whitespace rows give the paper's full horizontal span, even with dense paragraphs.
        var best = (start: 0, end: 0)
        for y in stride(from: 166, to: h - 30, by: 19) {
            var start = 0
            for x in 0...w {
                if x == w || !white(x, y) {
                    if x - start > best.end - best.start && start < w * 2 / 3 { best = (start, x) }
                    start = x + 1
                }
            }
        }
        guard best.end - best.start > w / 3 else { return fallback }
        let x = min(w - 1, best.start + 7)
        var top = 140, bottom = h - 28
        while top < bottom && !white(x, top) { top += 1 }
        while bottom > top && !white(x, bottom - 1) { bottom -= 1 }
        guard bottom - top > 100 else { return fallback }
        return CGRect(x: best.start + 3, y: top + 3, width: best.end - best.start - 6, height: bottom - top - 6)
    }

    static func group(lines: [(String, CGRect)]) -> [OfficeReadBlock] {
        let sorted = lines.filter { !$0.0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { abs($0.1.minY - $1.1.minY) > 5 ? $0.1.minY < $1.1.minY : $0.1.minX < $1.1.minX }
        var blocks: [OfficeReadBlock] = []
        for (text, rect) in sorted.prefix(180) {
            if var last = blocks.last, let previous = last.lines.last,
               rect.minY >= previous.minY + previous.height * 0.5, rect.minY - previous.maxY < max(8, previous.height * 0.9),
               abs(previous.height - rect.height) < max(4, previous.height * 0.3),
               abs(last.rect.minX - rect.minX) < max(24, rect.height * 1.6), last.source.count + text.count < 1600 {
                last.source += " " + text; last.rect = last.rect.union(rect); last.lines.append(rect)
                blocks[blocks.count - 1] = last
            } else {
                blocks.append(OfficeReadBlock(id: blocks.count, source: text, rect: rect, lines: [rect]))
            }
        }
        return blocks
    }
}

/// Request tickets prevent old pages or languages from filling the currently visible viewport.
@MainActor final class OfficeReadingPage: ObservableObject {
    @Published private(set) var blocks: [OfficeReadBlock] = []
    @Published private(set) var viewport = CGRect.zero
    @Published private(set) var layout: OfficePageLayout = .document
    private(set) var ticket = UUID()
    func invalidate() { ticket = UUID(); blocks = []; layout = .document }
    @discardableResult func load(_ page: OfficePageSnapshot) -> UUID {
        ticket = UUID(); viewport = page.viewport; blocks = page.blocks; layout = page.layout; return ticket
    }
    func clearTranslations() { ticket = UUID(); blocks = blocks.map { var b = $0; b.translation = nil; return b } }
    @discardableResult func apply(_ texts: [String], indices: [Int], ticket: UUID) -> Bool {
        guard self.ticket == ticket, texts.count == indices.count, indices.allSatisfy({ blocks.indices.contains($0) }) else { return false }
        for (i, text) in zip(indices, texts) { blocks[i].translation = text }
        return true
    }
    func hit(at point: CGPoint) -> OfficeReadBlock? {
        blocks.first { $0.lines.contains { $0.insetBy(dx: -4, dy: -3).contains(point) } }
    }
    var completed: Int { blocks.filter { $0.translation != nil }.count }
}
