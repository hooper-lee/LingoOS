import SwiftUI
import AppKit

/// One shell for the page, selected text and the result. Its header never changes position.
struct OfficeReadingToolbar: View {
    @ObservedObject var controller: OfficeReadingController
    @ObservedObject var page: OfficeReadingPage
    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("LingoOS")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .overlay(FloatingPanelDragHandle(onDrag: controller.pinBar))
                        .help(controller.documentTitle + " · 拖动面板")

                    Picker("目标语言", selection: Binding(get: { controller.targetLanguageCode }, set: { controller.targetLanguageCode = $0; controller.changeLanguage() })) {
                        ForEach(TargetLanguage.catalog) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .frame(width: 126)
                    .disabled(controller.selectionLoading || controller.result?.writing == true || controller.result?.didWrite == true)

                    FloatingPanelDragHandle(onDrag: controller.pinBar)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .help("按住空白处拖动控制条")

                    if proxy.size.width >= 540 { scope }

                    Button { controller.stop() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(MacIconButtonStyle())
                    .help("关闭文档翻译")
                    .disabled(controller.result?.writing == true)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)

                if proxy.size.width < 540 {
                    HStack { scope; Spacer() }
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                }

                HStack(spacing: 8) {
                    if controller.hasSelection { selectionActions } else { pageActions }
                    Spacer(minLength: 0)
                    more
                }
                .padding(.horizontal, 12)
                .frame(height: 40)

                HStack(spacing: 7) {
                    if controller.selectionLoading || controller.result?.state == .loading || (controller.result == nil && !controller.hasSelection && controller.busy) {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: controller.result?.state == .failed ? "exclamationmark.circle" : controller.hasSelection ? "text.cursor" : "checkmark")
                            .foregroundStyle(controller.result?.state == .failed ? Color.orange : Color.accentColor)
                    }
                    Text(status).lineLimit(1).help(status)
                    Spacer(minLength: 0)
                    if !controller.hasSelection && controller.result == nil && (controller.phase == .failed || controller.phase == .waiting) {
                        Button("刷新") { controller.refresh() }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 15)
                .frame(height: 35)

                if let result = controller.result {
                    Divider()
                    OfficeInlineResult(model: result).id(ObjectIdentifier(result))
                }
            }
        }
        .floatingPanelShell(cornerRadius: 14)
    }
    private var status: String {
        if controller.selectionLoading { return "正在读取选中文字…" }
        if let result = controller.result {
            if result.writing { return "正在写入原选区，请稍候…" }
            if let message = result.writeMessage { return message }
            switch result.state {
            case .idle, .loading: return "正在生成" + result.operation.resultLabel + "…"
            case .failed: return "处理未完成 · 在下方重试"
            case .done: return result.canWrite && result.operation.canReplace ? "已完成 · 确认后才替换或插入原文" : "已完成 · 结果显示在下方"
            }
        }
        return controller.hasSelection ? controller.selectionStatus : controller.status
    }
    private var scope: some View {
        HStack(spacing: 8) {
            Text(controller.hasSelection ? "选中文字" : "当前可见页")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
            if controller.hasSelection || controller.result != nil {
                Button("返回当前页") { controller.returnToPage() }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .disabled(controller.result?.writing == true)
            }
        }
    }
    private var pageActions: some View {
        HStack(spacing: 3) {
            ForEach(OfficeReadingController.Mode.allCases, id: \.self) { mode in
                action(mode.rawValue, selected: controller.mode == mode) { controller.setMode(mode) }
            }
            action("总结") { controller.summarizePage() }.disabled(page.blocks.isEmpty || controller.result?.writing == true)
        }
    }
    private var selectionActions: some View {
        HStack(spacing: 3) {
            ForEach([SelectionAction.translate, .explain, .summarize, .copy]) { item in
                action(item == .copy ? "复制原文" : item.rawValue, selected: (controller.result?.operation ?? .translate) == item) { controller.performSelection(item) }
            }
        }.disabled(controller.selectionActionBusy)
    }
    private func action(_ title: String, selected: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 30)
        }
        .buttonStyle(MacHoverButtonStyle(selected: selected, cornerRadius: 7))
    }
    private var more: some View {
        Menu {
            if controller.hasSelection {
                Button("重新读取选中文字", action: LingoActions.selection)
                if controller.selection?.canWrite == true { Button("润色选中文字") { controller.performSelection(.polish) } }
            } else {
                Button("刷新当前页") { controller.refresh() }
                Toggle("自动更新可见内容", isOn: $controller.autoUpdate)
                Button("翻译选中文字…", action: LingoActions.selectionTranslation)
            }
            Divider()
            Button("导出整份译本", action: LingoActions.exportCurrentDocument)
            Button("打开工作台") { MainWindowController.shared.show(pane: .documents) }
        } label: { Text("更多").font(.system(size: 12)) }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(controller.selectionActionBusy)
    }
}

/// Inline result: one scrolling content area, one fixed action row, no second title or language picker.
private struct OfficeInlineResult: View {
    @ObservedObject var model: SelectionCardModel
    @State private var showSource = false
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button(showSource ? "收起原文" : "查看原文 · \(model.source.count) 字") { showSource.toggle() }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if model.state == .done {
                            Button { SelectionCardController.shared.speak(model.translation) } label: {
                                Image(systemName: "speaker.wave.2")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(MacIconButtonStyle(size: 24))
                            .help("朗读结果")
                        }
                    }
                    if showSource {
                        Text(model.source)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    switch model.state {
                    case .idle, .loading:
                        if !model.translation.isEmpty {
                            Text(model.translation)
                                .font(.body)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(model.translation.isEmpty ? ("正在生成" + model.operation.resultLabel + "…") : "生成中…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    case .failed:
                        Text(model.error ?? "处理失败，请重试。")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    case .done:
                        if model.editingTranslation && !model.didWrite {
                            TextEditor(text: $model.translation)
                                .font(.body)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 150)
                                .padding(6)
                                .background(LingoTheme.textSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor.opacity(0.45)))
                        } else {
                            Text(model.translation)
                                .font(.body)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        if let note = model.readOnlyNote { Text(note).font(.caption).foregroundStyle(.secondary) }
                        if let error = model.error { Text(error).font(.callout).foregroundStyle(.orange) }
                    }
                    if model.conversationReady || !model.conversation.isEmpty {
                        ExplanationConversationHistory(model: model)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            if model.conversationReady {
                ExplanationConversationComposer(model: model)
            }
            if model.operation != .explain {
                if model.conversationReady { Divider() }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { resultActions; Spacer(minLength: 0) }
                    ScrollView(.horizontal, showsIndicators: true) { HStack(spacing: 8) { resultActions } }
                }
                .padding(.horizontal, 14)
                .frame(height: 51)
            }
        }
    }
    @ViewBuilder private var resultActions: some View {
        let disabled = model.writing || (model.state != .failed && (model.state != .done || model.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        if model.state == .failed {
            Button {
                SelectionCardController.shared.retry(card: model)
            } label: {
                Label("重试", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(model.writing)
        } else {
            CopyActionButton(title: "复制结果", style: .bordered, font: .callout) {
                model.translation
            }
            .disabled(model.writing || model.state != .done)

            if model.canWrite && model.operation.canReplace && !model.didWrite {
                Button {
                    model.editingTranslation.toggle()
                } label: {
                    Label(model.editingTranslation ? "完成编辑" : "编辑译文", systemImage: "pencil")
                }
                .buttonStyle(.bordered)
                .disabled(disabled)

                Button {
                    SelectionCardController.shared.replaceSelection(with: model.translation)
                } label: {
                    Label("替换选中内容", systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
                .disabled(disabled)

                Button {
                    SelectionCardController.shared.insertTranslation(model.translation)
                } label: {
                    Label(model.insertionTitle, systemImage: "plus.square")
                }
                .buttonStyle(.bordered)
                .disabled(disabled)
            }
        }
    }
}

struct OfficeHoverBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(3)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .floatingPanelShell(cornerRadius: 10)
    }
    static func size(text: String, visible: CGSize) -> CGSize {
        let width = min(380, max(180, visible.width - 24))
        let style = NSMutableParagraphStyle(); style.lineSpacing = 3
        let measured = (text as NSString).boundingRect(with: CGSize(width: width - 28, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: style])
        return CGSize(width: width, height: min(max(45, ceil(measured.height) + 24), max(45, visible.height - 32)))
    }
}

/// Read-only paint at the original paragraph positions. The host keeps all input and scrolling.
final class OfficePageCanvas: NSView {
    override var isFlipped: Bool { true }
    var viewport = CGRect.zero
    var blocks: [OfficeReadBlock] = []
    var layout: OfficePageLayout = .document
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for block in blocks {
            guard let text = block.translation else { continue }
            let absoluteSlot = layout == .spreadsheet
                ? Self.spreadsheetSlot(for: block, among: blocks, viewport: viewport)
                : Self.slot(for: block, among: blocks, viewport: viewport)
            let slot = absoluteSlot.offsetBy(dx: -viewport.minX, dy: -viewport.minY)
            guard slot.width > 20, slot.height > 8 else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: slot).addClip()
            let area = slot.insetBy(dx: 3, dy: 2)
            let style = NSMutableParagraphStyle(); style.lineSpacing = layout == .spreadsheet ? 1 : 2
            style.lineBreakMode = layout == .spreadsheet ? .byCharWrapping : .byWordWrapping
            var font = layout == .spreadsheet
                ? min(12, max(9, (block.lines.first?.height ?? 14) * 0.68))
                : min(20, max(11, (block.lines.first?.height ?? 16) * 0.85))
            let minimumFont: CGFloat = layout == .spreadsheet ? 7.5 : 9
            func attributes(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
                [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
            }
            while font > minimumFont {
                let measured = (text as NSString).boundingRect(with: CGSize(width: area.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(font))
                if measured.height <= area.height { break }; font -= 0.5
            }
            let height = (text as NSString).boundingRect(with: CGSize(width: area.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(font)).height
            let painted = layout == .spreadsheet
                ? slot
                : CGRect(x: slot.minX, y: slot.minY, width: slot.width, height: min(slot.height, max(block.rect.height + 4, ceil(height) + 4)))
            NSColor.textBackgroundColor.setFill(); NSBezierPath(roundedRect: painted, xRadius: 3, yRadius: 3).fill()
            (text as NSString).draw(with: area, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attributes(font))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    static func slot(for block: OfficeReadBlock, among blocks: [OfficeReadBlock], viewport: CGRect) -> CGRect {
        let x = max(viewport.minX, block.rect.minX - 3)
        var right = viewport.maxX - 6
        // Respect adjacent columns as well as the next paragraph below.
        for other in blocks where other.id != block.id && other.rect.minX > block.rect.maxX && other.rect.intersects(CGRect(x: other.rect.minX, y: block.rect.minY, width: other.rect.width, height: block.rect.height)) {
            right = min(right, other.rect.minX - 5)
        }
        let width = max(block.rect.width, min(right - x, max(block.rect.width + 8, 260)))
        var bottom = min(viewport.maxY - 3, block.rect.maxY + 100)
        for other in blocks where other.id != block.id && other.rect.minY > block.rect.minY + 4 && other.rect.maxX > x && other.rect.minX < x + width {
            bottom = min(bottom, other.rect.minY - 4)
        }
        return CGRect(x: x, y: block.rect.minY - 2, width: min(width, viewport.maxX - x), height: max(8, bottom - block.rect.minY + 2)).intersection(viewport)
    }

    /// Spreadsheet OCR returns text bounds rather than cell bounds. Infer a conservative
    /// cell-sized slot from the nearest text anchors in the same row/column. Unlike the
    /// document layout, this never grants a paragraph an extra 260×100 points that could
    /// cover neighbouring cells. Long translations are clipped here and remain fully
    /// available through the hover bubble.
    static func spreadsheetSlot(for block: OfficeReadBlock, among blocks: [OfficeReadBlock], viewport: CGRect) -> CGRect {
        let lineHeight = max(10, block.lines.first?.height ?? block.rect.height)
        let left = max(viewport.minX, block.rect.minX - 4)
        let sameRow = blocks.filter {
            $0.id != block.id && $0.rect.minX > block.rect.minX + 8 &&
            $0.rect.minY < block.rect.maxY + lineHeight * 0.8 &&
            $0.rect.maxY > block.rect.minY - lineHeight * 0.8
        }
        let globalRight = blocks.filter { $0.rect.minX > block.rect.maxX + 6 }
            .map(\.rect.minX).min()
        let right = min(viewport.maxX - 2,
                        sameRow.map(\.rect.minX).min().map { $0 - 4 }
                        ?? globalRight.map { $0 - 4 }
                        ?? max(block.rect.maxX + 5, left + 220))

        let below = blocks.filter {
            $0.id != block.id && $0.rect.minY > block.rect.minY + max(6, lineHeight * 0.65) &&
            $0.rect.maxX > left + 2 && $0.rect.minX < right - 2
        }.map(\.rect.minY).min()
        let bottom = min(viewport.maxY - 2,
                         below.map { $0 - 3 } ?? max(block.rect.maxY + 5, block.rect.minY + lineHeight * 2.4))
        return CGRect(x: left, y: max(viewport.minY, block.rect.minY - 3),
                      width: max(22, right - left), height: max(12, bottom - block.rect.minY + 3))
            .intersection(viewport)
    }
}
