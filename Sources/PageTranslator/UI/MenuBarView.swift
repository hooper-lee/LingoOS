import SwiftUI
import AppKit

struct MenuBarView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var overlay = GlobalOverlayController.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                LingoMark(size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("LingoOS").font(.system(size: 17, weight: .bold))
                    Text("Your Mac, in your language.").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("2.0").font(.system(size: 9, weight: .medium)).foregroundStyle(LingoTheme.accent)
                    .padding(5).background(LingoTheme.accent.opacity(0.08), in: Capsule())
            }
            Button { open(.home) } label: { Label("打开完整工作台", systemImage: "sidebar.left") }
                .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("全局翻译模式").font(.system(size: 12, weight: .semibold))
                    Text("让当前应用，说你的语言").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("全局翻译", isOn: Binding(get: { overlay.isRunning }, set: { _ in LingoActions.global() })).labelsHidden().toggleStyle(.switch)
            }.padding(12).background(LingoTheme.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            VStack(spacing: 3) {
                row("划词翻译 / 原地替换", settings.hotkeyPanel.displayString, "cursorarrow") { LingoActions.selection() }
                row("截图翻译", "⌥S", "viewfinder") { LingoActions.ocr() }
                row("输入翻译", "⌥↩", "square.and.pencil") { LingoActions.writing() }
                row("翻译当前网页", settings.hotkeyInject.displayString, "globe") { LingoActions.web() }
                row("翻译当前窗口", "", "macwindow") { LingoActions.inContext { state.run(.panel) } }
                row("文件翻译", "", "doc.text") { open(.documents) }
                row("实时字幕", "麦克风", "waveform") { open(.live) }
                row("AI 理解", "", "sparkles") { open(.ai) }
            }
            Divider()
            HStack {
                Button("工作台") { open(.home) }
                Button("设置") { open(.settings) }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
        }.padding(16).frame(width: 300).background(Color(nsColor: .windowBackgroundColor)).tint(LingoTheme.accent)
    }
    private func open(_ pane: AppState.MainPane) { AppDelegate.shared?.closeMenu(); MainWindowController.shared.show(pane: pane) }
    private func row(_ title: String, _ key: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(LingoTheme.accent)
                Text(title)
                Spacer()
                Text(key).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
            }.font(.system(size: 12)).padding(.horizontal, 8).frame(height: 31).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
