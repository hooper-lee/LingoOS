import SwiftUI
import AppKit

/// Standard macOS status-bar popover shown on left-click.
struct MenuBarView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var overlay = GlobalOverlayController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LingoMark(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("LingoOS")
                        .font(.headline)
                    Text(settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "LLM 未配置" : settings.openAIModel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    open(nil)
                } label: {
                    Text("工作台")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 4)

            HStack(spacing: 10) {
                Image(systemName: "rectangle.2.swap")
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text("全局双语覆盖")
                        .font(.subheadline.weight(.medium))
                    Text("在当前应用原位叠加双语")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("全局双语覆盖", isOn: Binding(
                    get: { overlay.isRunning },
                    set: { _ in LingoActions.global() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Divider()

            VStack(spacing: 2) {
                row("划词翻译 / 替换", settings.hotkeyPanel.displayString, "cursorarrow") { LingoActions.selection() }
                row("截图翻译", settings.hotkeyRegion.displayString, "viewfinder") { LingoActions.ocr() }
                row("截图仅提字", settings.hotkeyRegionExtract.displayString, "doc.viewfinder") { LingoActions.ocrExtractOnly() }
                row("输入翻译", settings.hotkeyInput.displayString, "square.and.pencil") { LingoActions.writing() }
                row("剪贴板历史", settings.hotkeyClipboard.displayString, "doc.on.clipboard") { LingoActions.clipboard() }
                row("翻译当前网页", settings.hotkeyInject.displayString, "globe") { LingoActions.web() }
                row("翻译当前窗口", settings.hotkeyOCR.displayString, "macwindow") { LingoActions.inContext { state.run(.panel) } }
                row("文件翻译", "", "doc.text") { open(.documents) }
                row("实时字幕", "", "waveform") { open(.live) }
                row("AI 助手", "", "sparkles") { open(.ai) }
            }

            Divider()

            VStack(spacing: 2) {
                footerRow("打开完整工作台…", shortcut: "⌘0") { open(nil) }
                footerRow("使用指引…", shortcut: "") {
                    state.showOnboarding = true
                    open(.home)
                }
                footerRow("设置…", shortcut: "⌘,") { open(.settings) }
                footerRow("退出 LingoOS", shortcut: "⌘Q") { NSApp.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 288)
    }

    private func open(_ pane: AppState.MainPane? = nil) {
        AppDelegate.shared?.closeMenu()
        MainWindowController.shared.show(pane: pane)
    }

    private func row(_ title: String, _ key: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer()
                if !key.isEmpty {
                    Text(key)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
        .buttonStyle(MacMenuRowButtonStyle())
    }

    private func footerRow(_ title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer()
                Text(shortcut)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
        }
        .buttonStyle(MacMenuRowButtonStyle())
    }
}
