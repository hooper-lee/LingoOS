import AppKit
import PDFKit

/// Exports the complete PDF as a reviewable bilingual document. Every source page is retained,
/// followed by a translated copy that draws on top of the original page whenever PDFKit exposes
/// reliable line bounds. This preserves tables, artwork and page furniture instead of rebuilding
/// the page as a plain text document. OCR-only pages fall back to an appended translation page.
@MainActor
enum PDFTranslationExporter {
    enum ExportError: LocalizedError {
        case unreadable, locked, empty, writeFailed
        var errorDescription: String? {
            switch self {
            case .unreadable: return "无法打开这个 PDF 文件。"
            case .locked: return "这个 PDF 受密码保护，当前无法读取全文。请先在 WPS 或“预览”中解除密码保护后再导出整份译本。"
            case .empty: return "整份 PDF 没有识别到可翻译文字；扫描页 OCR 也没有读取到内容。"
            case .writeFailed: return "译文 PDF 写入失败。"
            }
        }
    }

    private struct PageSource {
        let pageIndex: Int
        let blocks: [String]
        let layoutBlocks: [LayoutBlock]
    }

    fileprivate struct LayoutBlock {
        let text: String
        let bounds: CGRect
    }

    static func export(path: String,
                       languageSuffix: String,
                       translate: @escaping ([String]) async throws -> [String],
                       openResult: Bool = true,
                       progress: @escaping (Int, Int) -> Void = { _, _ in }) async throws -> URL {
        let sourceURL = URL(fileURLWithPath: path)
        guard let source = PDFDocument(url: sourceURL) else { throw ExportError.unreadable }
        if source.isLocked { _ = source.unlock(withPassword: "") }
        guard !source.isLocked else { throw ExportError.locked }

        var pages: [PageSource] = []
        var flat: [String] = []
        var ranges: [Range<Int>] = []
        for pageIndex in 0..<source.pageCount {
            try Task.checkCancellation()
            guard let page = source.page(at: pageIndex) else {
                pages.append(PageSource(pageIndex: pageIndex, blocks: [], layoutBlocks: []))
                ranges.append(flat.count..<flat.count)
                continue
            }
            let layoutBlocks = selectableLineBlocks(on: page)
            var blocks = layoutBlocks.map(\.text)
            if blocks.isEmpty { blocks = cleanLines(page.string ?? "") }
            if blocks.isEmpty, let image = pageImage(page) {
                blocks = try await OCRCapture.recognizedParagraphs(image: image)
            }
            let start = flat.count
            flat.append(contentsOf: blocks)
            ranges.append(start..<flat.count)
            pages.append(PageSource(pageIndex: pageIndex, blocks: blocks, layoutBlocks: layoutBlocks))
        }
        guard !flat.isEmpty else { throw ExportError.empty }

        var translated = [String](repeating: "", count: flat.count)
        var completed = 0
        for start in stride(from: 0, to: flat.count, by: 12) {
            try Task.checkCancellation()
            let indices = Array(start..<min(start + 12, flat.count))
            let output = try await translate(indices.map { flat[$0] })
            guard output.count == indices.count else { throw TranslateError.badResponse("PDF 译文数量与原文不一致") }
            for (index, text) in zip(indices, output) { translated[index] = text }
            completed += indices.count
            progress(completed, flat.count)
        }

        let result = PDFDocument()
        let sourceName = sourceURL.lastPathComponent
        for (pageOffset, pageInfo) in pages.enumerated() {
            try Task.checkCancellation()
            guard let original = source.page(at: pageInfo.pageIndex) else { continue }
            if let retained = original.copy() as? PDFPage { result.insert(retained, at: result.pageCount) }

            let pageRange = ranges[pageOffset]
            if !pageInfo.layoutBlocks.isEmpty, pageInfo.layoutBlocks.count == pageRange.count {
                let pageTranslations = pageRange.map { translated[$0] }
                guard let translatedPage = makeLayoutPage(original: original,
                                                          blocks: pageInfo.layoutBlocks,
                                                          translations: pageTranslations) else {
                    throw ExportError.writeFailed
                }
                result.insert(translatedPage, at: result.pageCount)
                continue
            }
            let pageText = pageRange.isEmpty
                ? "（本页没有识别到可翻译文字，请查看前一页保留的原始页面。）"
                : pageRange.map { translated[$0] }.joined(separator: "\n\n")
            let originalBounds = original.bounds(for: .mediaBox)
            let size = CGSize(width: max(520, originalBounds.width), height: max(700, originalBounds.height))
            let chunks = paginate(pageText, pageSize: size)
            for (part, chunk) in chunks.enumerated() {
                let title = "第 \(pageInfo.pageIndex + 1) / \(source.pageCount) 页译文" + (chunks.count > 1 ? "（\(part + 1)/\(chunks.count)）" : "")
                guard let translatedPage = makePage(text: chunk, title: title, sourceName: sourceName, size: size) else {
                    throw ExportError.writeFailed
                }
                result.insert(translatedPage, at: result.pageCount)
            }
        }

        let base = sourceURL.deletingPathExtension().lastPathComponent
        let destination = uniqueDestination(in: sourceURL.deletingLastPathComponent(), base: base, suffix: languageSuffix)
        guard result.write(to: destination) else { throw ExportError.writeFailed }
        if openResult { NSWorkspace.shared.open(destination) }
        return destination
    }

    private static func cleanLines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map {
            $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { $0.count >= 2 }
    }

    private static func selectableLineBlocks(on page: PDFPage) -> [LayoutBlock] {
        guard page.numberOfCharacters > 0,
              let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else { return [] }
        let pageBounds = page.bounds(for: .mediaBox)
        return selection.selectionsByLine().compactMap { line in
            guard let raw = line.string else { return nil }
            let text = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2 else { return nil }
            let bounds = line.bounds(for: page).intersection(pageBounds)
            guard !bounds.isNull, bounds.width > 2, bounds.height > 2 else { return nil }
            return LayoutBlock(text: text, bounds: bounds)
        }
    }

    private static func pageImage(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let width: CGFloat = 1800
        let height = min(2600, max(1200, width * bounds.height / max(1, bounds.width)))
        let image = page.thumbnail(of: CGSize(width: width, height: height), for: .mediaBox)
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func paginate(_ text: String, pageSize: CGSize) -> [String] {
        let source = text as NSString
        let bodyWidth = max(280, pageSize.width - 84)
        let bodyHeight = max(380, pageSize.height - 126)
        let style = NSMutableParagraphStyle(); style.lineSpacing = 5; style.paragraphSpacing = 7
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: style,
            .foregroundColor: NSColor.labelColor
        ]
        func fits(_ range: NSRange) -> Bool {
            source.substring(with: range).boundingRect(with: CGSize(width: bodyWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes).height <= bodyHeight
        }
        var pages: [String] = []
        var location = 0
        while location < source.length {
            var low = 1, high = source.length - location, best = 1
            while low <= high {
                let middle = (low + high) / 2
                if fits(NSRange(location: location, length: middle)) { best = middle; low = middle + 1 }
                else { high = middle - 1 }
            }
            if location + best < source.length, best > 80 {
                let candidate = NSRange(location: location + best / 2, length: best - best / 2)
                let tail = source.substring(with: candidate) as NSString
                let newline = tail.range(of: "\n", options: .backwards)
                let space = tail.range(of: " ", options: .backwards)
                let cut = newline.location != NSNotFound ? newline.location : space.location
                if cut != NSNotFound { best = best / 2 + cut + 1 }
            }
            let chunk = source.substring(with: NSRange(location: location, length: best))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { pages.append(chunk) }
            location += best
            while location < source.length, let scalar = UnicodeScalar(source.character(at: location)),
                  CharacterSet.whitespacesAndNewlines.contains(scalar) { location += 1 }
        }
        return pages.isEmpty ? ["（本页无译文）"] : pages
    }

    private static func makePage(text: String, title: String, sourceName: String, size: CGSize) -> PDFPage? {
        let view = PDFTranslationPageView(frame: CGRect(origin: .zero, size: size), text: text,
                                          title: title, sourceName: sourceName)
        return PDFDocument(data: view.dataWithPDF(inside: view.bounds))?.page(at: 0)
    }

    private static func makeLayoutPage(original: PDFPage,
                                       blocks: [LayoutBlock],
                                       translations: [String]) -> PDFPage? {
        let bounds = original.bounds(for: .mediaBox)
        let view = PDFTranslatedLayoutView(frame: CGRect(origin: .zero, size: bounds.size),
                                           page: original, mediaBounds: bounds,
                                           blocks: Array(zip(blocks, translations)))
        return PDFDocument(data: view.dataWithPDF(inside: view.bounds))?.page(at: 0)
    }

    private static func uniqueDestination(in directory: URL, base: String, suffix: String) -> URL {
        var candidate = directory.appendingPathComponent("\(base).\(suffix).pdf")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base).\(suffix)-\(index).pdf")
            index += 1
        }
        return candidate
    }
}

private final class PDFTranslatedLayoutView: NSView {
    let page: PDFPage
    let mediaBounds: CGRect
    let blocks: [(PDFTranslationExporter.LayoutBlock, String)]
    let pageBitmap: NSBitmapImageRep?

    init(frame: CGRect, page: PDFPage, mediaBounds: CGRect,
         blocks: [(PDFTranslationExporter.LayoutBlock, String)]) {
        self.page = page; self.mediaBounds = mediaBounds; self.blocks = blocks
        let thumbnail = page.thumbnail(of: mediaBounds.size, for: .mediaBox)
        self.pageBitmap = thumbnail.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: -mediaBounds.minX, y: -mediaBounds.minY)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()

        for (block, translation) in blocks where !translation.isEmpty && translation != block.text {
            var rect = block.bounds.offsetBy(dx: -mediaBounds.minX, dy: -mediaBounds.minY)
                .intersection(bounds)
            guard !rect.isNull else { continue }
            rect = rect.insetBy(dx: -0.4, dy: -0.25).intersection(bounds)
            let background = sampledBackground(around: block.bounds)
            background.setFill()
            rect.fill()

            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byClipping
            style.alignment = .left
            let fontSize = fittedFontSize(for: translation, in: rect, style: style)
            let rgb = background.usingColorSpace(.deviceRGB) ?? .white
            let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
            (translation as NSString).draw(with: rect,
                                           options: [.usesLineFragmentOrigin, .usesFontLeading],
                                           attributes: [.font: NSFont.systemFont(ofSize: fontSize),
                                                        .foregroundColor: luminance < 0.48 ? NSColor.white : NSColor.black,
                                                        .paragraphStyle: style])
        }
    }

    private func fittedFontSize(for text: String, in rect: CGRect, style: NSParagraphStyle) -> CGFloat {
        var low: CGFloat = 4, high = max(5, min(22, rect.height * 0.92)), best: CGFloat = 4
        while high - low > 0.25 {
            let size = (low + high) / 2
            let measured = (text as NSString).boundingRect(
                with: CGSize(width: .greatestFiniteMagnitude, height: rect.height),
                options: [.usesFontLeading],
                attributes: [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: style])
            if measured.width <= rect.width + 0.5 && measured.height <= rect.height + 0.5 {
                best = size; low = size
            } else {
                high = size
            }
        }
        return best
    }

    private func sampledBackground(around pageRect: CGRect) -> NSColor {
        guard let bitmap = pageBitmap, bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return .white }
        let xValues = [pageRect.minX + 1, pageRect.midX, pageRect.maxX - 1]
        let yValues = [pageRect.minY - 1.5, pageRect.maxY + 1.5]
        var buckets: [String: (count: Int, red: CGFloat, green: CGFloat, blue: CGFloat)] = [:]
        for pageX in xValues {
            for pageY in yValues {
                let x = Int(((pageX - mediaBounds.minX) / max(1, mediaBounds.width)) * CGFloat(bitmap.pixelsWide - 1))
                // PDF coordinates start at the lower-left; the bitmap rows returned by the
                // thumbnail start at the upper-left.
                let y = Int(((mediaBounds.maxY - pageY) / max(1, mediaBounds.height)) * CGFloat(bitmap.pixelsHigh - 1))
                guard x >= 0, x < bitmap.pixelsWide, y >= 0, y < bitmap.pixelsHigh,
                      let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let key = "\(Int(color.redComponent * 12))-\(Int(color.greenComponent * 12))-\(Int(color.blueComponent * 12))"
                let old = buckets[key] ?? (0, 0, 0, 0)
                buckets[key] = (old.count + 1, old.red + color.redComponent,
                                old.green + color.greenComponent, old.blue + color.blueComponent)
            }
        }
        guard let best = buckets.values.max(by: { $0.count < $1.count }), best.count > 0 else { return .white }
        return NSColor(deviceRed: best.red / CGFloat(best.count), green: best.green / CGFloat(best.count),
                       blue: best.blue / CGFloat(best.count), alpha: 1)
    }
}

private final class PDFTranslationPageView: NSView {
    let text: String
    let pageTitle: String
    let sourceName: String

    init(frame: CGRect, text: String, title: String, sourceName: String) {
        self.text = text; self.pageTitle = title; self.sourceName = sourceName
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        let margin: CGFloat = 42
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.27, green: 0.24, blue: 0.82, alpha: 1)
        ]
        (pageTitle as NSString).draw(at: CGPoint(x: margin, y: 30), withAttributes: titleAttributes)
        NSColor.separatorColor.setFill(); CGRect(x: margin, y: 60, width: bounds.width - margin * 2, height: 1).fill()

        let style = NSMutableParagraphStyle(); style.lineSpacing = 5; style.paragraphSpacing = 7
        let bodyAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: style,
            .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1)
        ]
        (text as NSString).draw(with: CGRect(x: margin, y: 78, width: bounds.width - margin * 2,
                                             height: bounds.height - 126),
                                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: bodyAttributes)
        let footer = "LingoOS · \(sourceName)"
        (footer as NSString).draw(at: CGPoint(x: margin, y: bounds.height - 30), withAttributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray
        ])
    }
}
