import AppKit
import SwiftUI

struct ScreenshotToolbarActions {
    let onDragBy: (CGSize) -> Void
    let onPin: () -> Void
    let onTranslate: (TargetLanguage?) -> Void
    let onExtractText: () -> Void
    let onScanQR: () -> Void
    let onAskAI: () -> Void
    let onUndo: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let onToolChanged: () -> Void
}

struct ScreenshotToolbarView: View {
    @ObservedObject var state: ScreenshotStudioState
    @ObservedObject private var settings = AppSettings.shared
    let actions: ScreenshotToolbarActions

    private var translateSymbol: String {
        NSImage(systemSymbolName: "translate", accessibilityDescription: nil) != nil
            ? "translate"
            : "character.bubble"
    }

    private let drawingTools: [ScreenshotTool] = [
        .rectangle, .ellipse, .line, .arrow, .pen, .text, .highlighter
    ]
    private let privacyTools: [ScreenshotTool] = [
        .mosaic, .blur, .stepNumber
    ]

    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            if let toast = state.toastMessage {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                    .transition(.opacity)
            }

            HStack(spacing: 3) {
                ToolbarDragGrip(onDragBy: actions.onDragBy)
                    .frame(width: 14, height: 28)
                    .help("拖动工具栏")

                ForEach(drawingTools) { tool in
                    toolButton(tool)
                }

                separator

                ForEach(privacyTools) { tool in
                    toolButton(tool)
                }

                separator

                actionButton(icon: "pin", help: "贴图到屏幕", action: actions.onPin)

                HStack(spacing: 0) {
                    Button {
                        actions.onTranslate(nil)
                    } label: {
                        Image(systemName: translateSymbol)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 24, height: 28)
                    }
                    .buttonStyle(MacIconButtonStyle(size: 26, cornerRadius: 6))
                    .help("截图翻译（译为\(settings.targetLanguage.name)）")

                    Menu {
                        ForEach(TargetLanguage.catalog) { lang in
                            Button {
                                actions.onTranslate(lang)
                            } label: {
                                if lang.code == settings.targetLanguageCode {
                                    Label(lang.name, systemImage: "checkmark")
                                } else {
                                    Text(lang.name)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .frame(width: 12, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("切换翻译目标语言并翻译")
                }

                actionButton(icon: "text.viewfinder", help: "提取文字 (OCR 自动复制)", action: actions.onExtractText)
                actionButton(icon: "qrcode.viewfinder", help: "识别二维码 / 条形码", action: actions.onScanQR)
                actionButton(icon: "sparkles", help: "发送到 AI 助手提问", action: actions.onAskAI)

                separator

                Button(action: actions.onUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(size: 28, cornerRadius: 6))
                .disabled(!state.canUndo)
                .help("撤销标注 (⌘Z)")

                actionButton(icon: "arrow.down.to.line", help: "保存为 PNG (⌘S)", action: actions.onSave)

                Button(action: actions.onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red)
                }
                .buttonStyle(MacIconButtonStyle(size: 28, cornerRadius: 6))
                .help("取消截图 (Esc)")

                Button(action: actions.onConfirm) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.green)
                }
                .buttonStyle(MacIconButtonStyle(size: 28, cornerRadius: 6))
                .help("复制图片并完成 (Enter / ⌘C)")
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.24), radius: 14, y: 4)

            if let tool = state.activeTool {
                secondaryOptionsBar(for: tool)
            }
        }
        .padding(8)
        .fixedSize()
    }

    private var separator: some View {
        Divider()
            .frame(height: 18)
            .padding(.horizontal, 3)
    }

    private func toolButton(_ tool: ScreenshotTool) -> some View {
        let active = state.activeTool == tool
        return Button {
            state.toggleTool(tool)
            actions.onToolChanged()
        } label: {
            Image(systemName: tool.systemImage)
                .font(.system(size: 13, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.85))
        }
        .buttonStyle(MacIconButtonStyle(active: active, size: 28, cornerRadius: 6))
        .help(tool.displayName)
    }

    private func actionButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(MacIconButtonStyle(size: 28, cornerRadius: 6))
        .help(help)
    }

    private func secondaryOptionsBar(for tool: ScreenshotTool) -> some View {
        HStack(spacing: 8) {
            if tool.usesPrivacyIntensity {
                Text(tool == .mosaic ? "颗粒" : "模糊")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                ForEach(ScreenshotStrokeSize.allCases) { option in
                    let selected = state.strokeSize == option
                    Button {
                        state.strokeSize = option
                    } label: {
                        Circle()
                            .fill(selected ? Color.accentColor : Color.primary.opacity(0.62))
                            .frame(width: option.dotDiameter, height: option.dotDiameter)
                            .frame(width: 22, height: 22)
                            .background(
                                Circle()
                                    .fill(selected ? Color.accentColor.opacity(0.14) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(tool.usesPrivacyIntensity ? "强度：\(option.label)" : "粗细：\(option.label)")
                }
            }

            if !tool.usesPrivacyIntensity {
                Divider().frame(height: 16)

                HStack(spacing: 6) {
                    ForEach(Array(ScreenshotColor.palette.enumerated()), id: \.offset) { index, swatch in
                        let selected = state.selectedColorIndex == index
                        Button {
                            state.selectedColorIndex = index
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color(nsColor: swatch.nsColor))
                                    .frame(width: 15, height: 15)
                                Circle()
                                    .strokeBorder(
                                        swatch.red > 0.9 && swatch.green > 0.9 && swatch.blue > 0.9
                                            ? Color.black.opacity(0.25)
                                            : Color.white.opacity(0.75),
                                        lineWidth: 1
                                    )
                                    .frame(width: 15, height: 15)
                                if selected {
                                    Circle()
                                        .strokeBorder(Color.accentColor, lineWidth: 2)
                                        .frame(width: 21, height: 21)
                                }
                            }
                            .frame(width: 21, height: 21)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.42), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }
}

private struct ToolbarDragGrip: NSViewRepresentable {
    let onDragBy: (CGSize) -> Void

    func makeNSView(context: Context) -> GripNSView {
        let view = GripNSView()
        view.onDragBy = onDragBy
        return view
    }

    func updateNSView(_ nsView: GripNSView, context: Context) {
        nsView.onDragBy = onDragBy
    }

    final class GripNSView: NSView {
        var onDragBy: ((CGSize) -> Void)?

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            ctx.setFillColor(NSColor.secondaryLabelColor.withAlphaComponent(0.65).cgColor)
            let cols: [CGFloat] = [bounds.midX - 2.2, bounds.midX + 2.2]
            let rows: [CGFloat] = [bounds.midY - 4.5, bounds.midY, bounds.midY + 4.5]
            for x in cols {
                for y in rows {
                    ctx.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                }
            }
        }

        override func mouseDown(with event: NSEvent) {
            NSCursor.closedHand.push()
            var lastMouse = NSEvent.mouseLocation
            let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
            while let next = NSApp.nextEvent(
                matching: mask,
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) {
                if next.type == .leftMouseUp { break }
                let now = NSEvent.mouseLocation
                let dx = now.x - lastMouse.x
                let dy = now.y - lastMouse.y
                lastMouse = now
                if dx != 0 || dy != 0 {
                    onDragBy?(CGSize(width: dx, height: dy))
                }
            }
            NSCursor.pop()
        }
    }
}
