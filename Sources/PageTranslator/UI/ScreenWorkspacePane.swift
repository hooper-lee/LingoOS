import SwiftUI

struct ScreenWorkspacePane: View {
    @ObservedObject private var overlay = GlobalOverlayController.shared
    @ObservedObject private var monitor = TargetMonitor.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                WorkspaceHeading(eyebrow: "SCREEN & APPS", title: "先选择场景，再开始翻译。", subtitle: "在这里查看操作步骤和状态；开始后才切回目标应用。")
                VStack(alignment: .leading, spacing: 10) {
                    Label("当前目标：\(monitor.appName.isEmpty ? "尚未选择应用" : monitor.appName)", systemImage: "scope").font(.headline)
                    if !monitor.windowTitle.isEmpty { Text(monitor.windowTitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    Text("先切到需要翻译的应用，再点菜单栏图标返回这里。")
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).lingoCard()
                VStack(alignment: .leading, spacing: 16) {
                    Label("截图翻译", systemImage: "viewfinder").font(.headline)
                    Text("1  打开需要翻译的画面\n2  按 ⌥S 或点击下方按钮，拖拽框选区域\n3  在原区域查看译文，复制或关闭；Esc 取消框选")
                        .font(.callout).lineSpacing(8)
                    Button("开始框选截图") { LingoActions.ocr() }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, alignment: .leading).lingoCard()
                VStack(alignment: .leading, spacing: 16) {
                    Label("应用双语覆盖", systemImage: "rectangle.2.swap").font(.headline)
                    Text("读取目标应用中的文字，在原位置叠加双语。覆盖层不拦截鼠标，仍可点击与滚动。")
                        .font(.callout).foregroundStyle(.secondary)
                    Text(overlay.statusMessage).font(.callout)
                    HStack {
                        Button(overlay.isRunning ? "停止双语覆盖" : "开启双语覆盖") {
                            if overlay.isRunning { overlay.stop() } else { LingoActions.global() }
                        }.buttonStyle(.borderedProminent)
                        Text("停止入口始终保留在本页和菜单栏快捷操作中。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).lingoCard()
            }.padding(26)
        }
    }
}
