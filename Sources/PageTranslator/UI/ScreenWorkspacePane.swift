import SwiftUI

struct ScreenWorkspacePane: View {
    @ObservedObject private var overlay = GlobalOverlayController.shared
    @ObservedObject private var monitor = TargetMonitor.shared
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WorkspaceHeading(
                    eyebrow: "SCREEN & APPS",
                    title: "屏幕与应用",
                    subtitle: "查看当前目标窗口和步骤说明；开始操作后再切回目标应用。"
                )

                VStack(alignment: .leading, spacing: 8) {
                    Label("当前目标：\(monitor.appName.isEmpty ? "尚未选择应用" : monitor.appName)", systemImage: "scope")
                        .font(.headline)
                    if !monitor.windowTitle.isEmpty {
                        Text(monitor.windowTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Text("切到目标应用后，可通过快捷键或菜单栏快速调用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .lingoCard()

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("截图翻译与提字", systemImage: "viewfinder").font(.headline)
                        Spacer()
                        KeycapBadge(text: "⌥S")
                        KeycapBadge(text: "⌥⇧S")
                    }
                    Text("打开需要识别的画面后按 ⌥S 框选翻译，或按 ⌥⇧S 仅提取文字（框选时可按 Tab 切换模式，按 Esc 取消）。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button("开始框选翻译") { LingoActions.ocr() }
                            .buttonStyle(.borderedProminent)
                        Button("仅提字（纯 OCR）") { LingoActions.ocrExtractOnly() }
                            .buttonStyle(.bordered)
                    }
                    Toggle("智能合并段落断行（论文/双栏/英文连字符自动合并）", isOn: $settings.ocrSmartUnwrap)
                        .font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .lingoCard()

                VStack(alignment: .leading, spacing: 12) {
                    Label("应用双语覆盖", systemImage: "rectangle.2.swap").font(.headline)
                    Text("读取目标应用中的文字，在原位置叠加双语。覆盖层不拦截鼠标，仍可正常点击与滚动。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(overlay.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button(overlay.isRunning ? "停止双语覆盖" : "开启双语覆盖") {
                            if overlay.isRunning { overlay.stop() } else { LingoActions.global() }
                        }
                        .buttonStyle(.borderedProminent)
                        Text("停止入口始终保留在本页和菜单栏快捷操作中。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .lingoCard()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }
}
