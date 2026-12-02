import Foundation

/// Where a piece of captured content came from.
enum CaptureKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case browserScript = "browser-script"
    case accessibility = "accessibility"
    case ocr = "ocr"
    case document = "document"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .browserScript: return "浏览器脚本"
        case .accessibility: return "辅助功能 (AX)"
        case .ocr: return "屏幕 OCR"
        case .document: return "文档原文"
        }
    }

    var symbol: String {
        switch self {
        case .browserScript: return "globe"
        case .accessibility: return "accessibility"
        case .ocr: return "text.viewfinder"
        case .document: return "doc.text"
        }
    }
}

/// One translatable unit of text (a paragraph, a list item, an OCR line ...).
struct CapturedBlock: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    var text: String
    init(id: Int, text: String) { self.id = id; self.text = text }
}

/// A snapshot of "the current page".
struct CapturedPage: Identifiable, Sendable {
    let id: UUID
    var kind: CaptureKind
    var appName: String
    var appBundleID: String
    var title: String
    var url: String?
    var detectedLanguage: String?
    var blocks: [CapturedBlock]
    var capturedAt: Date
    /// Blocks that existed on the page but were dropped because of `maxBlocks`.
    var truncatedTotal: Int
    /// Only the on-screen portion was captured (AX / OCR).
    var partial: Bool
    /// Non-fatal caveat worth surfacing in the panel (e.g. "degraded to AX because the
    /// browser's JavaScript-from-Apple-Events switch is off").
    var warning: String?

    init(kind: CaptureKind,
         appName: String,
         appBundleID: String = "",
         title: String = "",
         url: String? = nil,
         detectedLanguage: String? = nil,
         blocks: [CapturedBlock] = [],
         capturedAt: Date = Date(),
         truncatedTotal: Int = 0,
         partial: Bool = false,
         warning: String? = nil) {
        self.id = UUID()
        self.kind = kind
        self.appName = appName
        self.appBundleID = appBundleID
        self.title = title
        self.url = url
        self.detectedLanguage = detectedLanguage
        self.blocks = blocks
        self.capturedAt = capturedAt
        self.truncatedTotal = truncatedTotal
        self.partial = partial
        self.warning = warning
    }

    var texts: [String] { blocks.map(\.text) }

    var fullText: String {
        blocks.map(\.text).joined(separator: "\n")
    }

    var characterCount: Int { blocks.reduce(0) { $0 + $1.text.count } }

    var isEmpty: Bool { characterCount < 2 }
}

enum CaptureError: LocalizedError {
    case noTarget
    case javascriptFromAppleEventsDisabled(String)
    case permissionMissing(String)
    case emptyContent(String)
    case providerUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .noTarget:
            return "找不到前台应用窗口。"
        case .javascriptFromAppleEventsDisabled(let app):
            let menuPath = app == "Safari"
                ? "菜单栏「开发」→ 勾选「允许 Apple 事件中的 JavaScript」（若无开发菜单，请先在 Safari 设置 → 高级 中开启）"
                : "菜单栏「视图 → 开发者」→ 勾选「允许 Apple 事件中的 JavaScript」"
            return """
            「\(app)」未开启网页脚本开关，暂时无法弹出网页内翻译条。

            开启步骤（仅需设置一次）：
            1. 切回 \(app)，点击顶部\(menuPath)
            2. 回到网页重新点击「翻译网页」（或按 ⌥⌘B）即可直接出现网页翻译条
            """
        case .permissionMissing(let detail):
            return detail
        case .emptyContent(let app):
            return "没有从 \(app) 抓到任何文字，页面可能是空的、被 canvas 渲染，或需要滚动加载。可试试「OCR 抓取」。"
        case .providerUnavailable(let detail):
            return detail
        }
    }
}

extension CapturedPage {
    /// Collapses runs of tiny fragments (menu labels, button captions…) into single blocks so
    /// the result list reads as paragraphs instead of one-word-per-row noise.
    /// Only safe for panel mode: injection needs 1:1 alignment with DOM nodes.
    func consolidatingShortBlocks(shortThreshold: Int = 28, maxMerged: Int = 240) -> CapturedPage {
        var merged: [CapturedBlock] = []
        var buffer: [String] = []
        var bufferLen = 0

        func flush() {
            guard !buffer.isEmpty else { return }
            let text = buffer.joined(separator: "　")
            merged.append(CapturedBlock(id: merged.count, text: text))
            buffer.removeAll()
            bufferLen = 0
        }

        for block in blocks {
            let isShort = block.text.count <= shortThreshold
            if isShort && bufferLen + block.text.count <= maxMerged {
                buffer.append(block.text)
                bufferLen += block.text.count
            } else {
                flush()
                merged.append(CapturedBlock(id: merged.count, text: block.text))
            }
        }
        flush()

        var copy = self
        copy.blocks = merged
        return copy
    }
}
