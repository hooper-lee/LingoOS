import Foundation
import AppKit

/// Produces a translated Office copy while preserving the package structure; mixed text runs may change.
///
/// Strategy per format (no third-party deps; OOXML is just a zip of XML):
///   * docx / pptx – paragraphs keep their runs; the whole translation goes into the paragraph's
///     first text run and the remaining runs are emptied, so styles/tables/layout survive.
///   * xlsx – every entry of `xl/sharedStrings.xml` is translated in place, so each cell keeps
///     its own formatting, column widths, formulas referencing other cells, etc.
///
/// The result is written next to the original as `<name>.<lang>-<unique-id>.<ext>` and opened with the
/// default app (WPS / Word / Excel …).
enum OfficeRewriter {

    enum RewriteError: LocalizedError {
        case unsupported(String)
        case zipFailed(String)
        case locked(String)
        var errorDescription: String? {
            switch self {
            case .unsupported(let ext): return "暂不支持保留格式翻译 .\(ext)"
            case .zipFailed(let detail): return "重新打包文档失败：\(detail)"
            case .locked(let name): return "「\(name)」正被 Office/WPS 打开占用。请先关闭该文档再试（否则改动会被它覆盖）。"
            }
        }
    }

    /// WPS/Word leave a `.~<name>` lock file next to an open document.
    static func isLocked(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let lock = url.deletingLastPathComponent()
            .appendingPathComponent(".~" + url.lastPathComponent)
        return FileManager.default.fileExists(atPath: lock.path)
    }

    /// Returns the URL of the translated copy (already opened in its default app).
    /// - Parameters:
    ///   - inPlace: rewrite the ORIGINAL file instead of producing a sibling copy.
    ///   - replacement: when provided, these strings are written verbatim (no translation) —
    ///     used by rollback, which restores the sources the app captured before rewriting.
    /// - Returns: the written URL plus the source paragraphs in document order (for rollback).
    static func translatedCopy(path: String,
                               ext: String,
                               languageSuffix: String,
                               inPlace: Bool = false,
                               replacement: [String]? = nil,
                               openResult: Bool = true,
                               translate: @escaping ([String]) async throws -> [String]) async throws -> (url: URL, sources: [String]) {
        guard ["docx", "pptx", "xlsx"].contains(ext) else { throw RewriteError.unsupported(ext) }
        if inPlace, isLocked(path) {
            throw RewriteError.locked((path as NSString).lastPathComponent)
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("pt-office-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        try run("/usr/bin/unzip", arguments: ["-q", "-o", path, "-d", work.path])

        var sources: [String] = []
        var restoreIndex = 0
        let effectiveTranslate: ([String]) async throws -> [String] = { input in
            if let replacement {
                guard restoreIndex + input.count <= replacement.count else { throw TranslateError.badResponse("回滚文字与文档不匹配") }
                defer { restoreIndex += input.count }
                return Array(replacement[restoreIndex..<(restoreIndex + input.count)])
            }
            sources.append(contentsOf: input)
            return try await translate(input)
        }

        switch ext {
        case "docx":
            let file = work.appendingPathComponent("word/document.xml")
            try await rewriteParagraphs(in: file, openTag: "<w:p", closeTag: "</w:p>", textTag: "w:t", translate: effectiveTranslate)
            // Headers / footers / text boxes live in their own parts.
            let wordDir = work.appendingPathComponent("word")
            let extraParts = (try? FileManager.default.contentsOfDirectory(at: wordDir, includingPropertiesForKeys: nil))?
                .filter { ["xml"].contains($0.pathExtension)
                    && ($0.lastPathComponent.hasPrefix("header") || $0.lastPathComponent.hasPrefix("footer")) } ?? []
            for part in extraParts {
                try await rewriteParagraphs(in: part, openTag: "<w:p", closeTag: "</w:p>", textTag: "w:t", translate: effectiveTranslate)
            }
        case "pptx":
            let slides = try xmlMembers(in: work, prefix: "ppt/slides/slide")
            for slide in slides {
                try await rewriteParagraphs(in: slide, openTag: "<a:p", closeTag: "</a:p>", textTag: "a:t", translate: effectiveTranslate)
            }
        case "xlsx":
            let file = work.appendingPathComponent("xl/sharedStrings.xml")
            if FileManager.default.fileExists(atPath: file.path) {
                try await rewriteSharedStrings(in: file, translate: effectiveTranslate)
            }
            for sheet in try xmlMembers(in: work, prefix: "xl/worksheets/sheet") {
                try await rewriteParagraphs(in: sheet, openTag: "<is", closeTag: "</is>", textTag: "t", translate: effectiveTranslate)
            }
        default:
            throw RewriteError.unsupported(ext)
        }

        let original = URL(fileURLWithPath: path)
        let base = original.deletingPathExtension().lastPathComponent
        let destination: URL = inPlace
            ? original
            : original.deletingLastPathComponent()
                .appendingPathComponent("\(base).\(languageSuffix)-\(UUID().uuidString.prefix(8)).\(ext)")
        try Task.checkCancellation()
        let staged = work.deletingLastPathComponent().appendingPathComponent("lingo-export-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: staged) }
        try run("/usr/bin/zip", arguments: ["-q", "-r", "-X", staged.path, "."], currentDirectory: work)
        try Task.checkCancellation()
        let data = try Data(contentsOf: staged)
        try data.write(to: destination, options: .atomic)

        if openResult { NSWorkspace.shared.open(destination) }
        return (destination, sources)
    }

    // MARK: - XML rewriting

    /// Paragraphs are rewritten in document order; each paragraph's translation replaces the
    /// content of its first text run and clears the rest.
    private static func rewriteParagraphs(in file: URL,
                                          openTag: String,
                                          closeTag: String,
                                          textTag: String,
                                          translate: @escaping ([String]) async throws -> [String]) async throws {
        var xml = try String(contentsOf: file, encoding: .utf8)

        // 1) collect paragraph texts in the same order DocumentCapture extracts them
        var paragraphs: [String] = []
        var paragraphRanges: [(Range<String.Index>, String)] = []
        var searchStart = xml.startIndex
        while let openRange = xml.range(of: openTag, range: searchStart..<xml.endIndex),
              let tagEnd = xml.range(of: ">", range: openRange.upperBound..<xml.endIndex),
              let closeRange = xml.range(of: closeTag, range: tagEnd.upperBound..<xml.endIndex) {
            let next = xml[openRange.upperBound]
            guard next == ">" || next == " " || next == "\n" else { searchStart = openRange.upperBound; continue }
            let inner = String(xml[tagEnd.upperBound..<closeRange.lowerBound])
            let line = DocumentCapture.texts(in: inner, tag: textTag).joined()
                .trimmingCharacters(in: .whitespaces)
            if line.count >= 2 {
                paragraphs.append(line)
                paragraphRanges.append((tagEnd.upperBound..<closeRange.lowerBound, inner))
            }
            searchStart = closeRange.upperBound
        }
        guard !paragraphs.isEmpty else { return }

        // 2) translate
        let translations = try await translate(paragraphs)

        // 3) rebuild the XML from the END so earlier ranges stay valid
        for (index, paragraphRange) in paragraphRanges.enumerated().reversed() {
            let inner = paragraphRange.1
            let translation = index < translations.count ? translations[index] : paragraphs[index]
            let newInner = replaceRunTexts(inner: inner, textTag: textTag, with: translation)
            xml.replaceSubrange(paragraphRange.0, with: newInner)
        }
        try xml.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Puts `translation` into the first text run of a paragraph and empties the others.
    private static func replaceRunTexts(inner: String, textTag: String, with translation: String) -> String {
        var out = ""
        var cursor = inner.startIndex
        var placed = false
        let open = "<\(textTag)"
        let close = "</\(textTag)>"
        while let openRange = inner.range(of: open, range: cursor..<inner.endIndex),
              let tagEnd = inner.range(of: ">", range: openRange.upperBound..<inner.endIndex) {
            let selfClosing = inner[inner.index(before: tagEnd.lowerBound)] == "/"
            out += inner[cursor..<tagEnd.upperBound]
            if selfClosing {
                cursor = tagEnd.upperBound
                continue
            }
            guard let closeRange = inner.range(of: close, range: tagEnd.upperBound..<inner.endIndex) else {
                cursor = tagEnd.upperBound
                continue
            }
            let content = placed ? "" : escapeXML(translation)
            placed = true
            out += content
            out += inner[closeRange.lowerBound..<closeRange.upperBound]
            cursor = closeRange.upperBound
        }
        out += inner[cursor..<inner.endIndex]
        return out
    }

    private static func rewriteSharedStrings(in file: URL,
                                             translate: @escaping ([String]) async throws -> [String]) async throws {
        let xml = try String(contentsOf: file, encoding: .utf8)
        let entries = DocumentCapture.texts(in: xml, tag: "t")
        guard !entries.isEmpty else { return }
        let translations = try await translate(entries)

        // Replace each <t>…</t> body in order (skip self-closing tags).
        var out = ""
        var cursor = xml.startIndex
        var index = 0
        let open = "<t"
        let close = "</t>"
        while let openRange = xml.range(of: open, range: cursor..<xml.endIndex),
              let tagEnd = xml.range(of: ">", range: openRange.upperBound..<xml.endIndex) {
            let selfClosing = xml[xml.index(before: tagEnd.lowerBound)] == "/"
            out += xml[cursor..<tagEnd.upperBound]
            if selfClosing {
                cursor = tagEnd.upperBound
                continue
            }
            guard let closeRange = xml.range(of: close, range: tagEnd.upperBound..<xml.endIndex) else {
                cursor = tagEnd.upperBound
                continue
            }
            let replacement = index < translations.count ? translations[index] : entries[index]
            index += 1
            out += escapeXML(replacement)
            out += xml[closeRange.lowerBound..<closeRange.upperBound]
            cursor = closeRange.upperBound
        }
        out += xml[cursor..<xml.endIndex]
        try out.write(to: file, atomically: true, encoding: .utf8)
    }

    private static func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
         .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - helpers

    private static func xmlMembers(in directory: URL, prefix: String) throws -> [URL] {
        let partPrefix = (prefix as NSString).lastPathComponent
        let slidesDir = directory.appendingPathComponent((prefix as NSString).deletingLastPathComponent)
        guard let files = try? FileManager.default.contentsOfDirectory(at: slidesDir,
                                                                       includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "xml" && $0.lastPathComponent.hasPrefix(partPrefix) }
            .sorted { lhs, rhs in
                let number: (URL) -> Int = { url in
                    let digits = url.deletingPathExtension().lastPathComponent
                        .components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                    return Int(digits) ?? 0
                }
                return number(lhs) < number(rhs)
            }
    }

    @discardableResult
    private static func run(_ executable: String,
                            arguments: [String],
                            currentDirectory: URL? = nil) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        if let currentDirectory { task.currentDirectoryURL = currentDirectory }
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw RewriteError.zipFailed(String(data: data, encoding: .utf8) ?? "exit \(task.terminationStatus)")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
