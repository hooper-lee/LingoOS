import SwiftUI

/// A quiet menu-bar utility, with a workspace for discovery, results and configuration.
struct MainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var aiAssistant = AIAssistantModel()
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    LingoMark(size: 38)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("LingoOS").font(.system(size: 21, weight: .bold))
                        Text("你的 Mac，你的语言").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 24).padding(.horizontal, 12)
                Text("工作空间").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).padding(12)
                ForEach(AppState.MainPane.allCases.filter { $0 != .settings }) { pane in nav(pane) }
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    Label(settings.localOnly ? "仅本地处理" : settings.providerID.shortName, systemImage: settings.localOnly ? "lock.shield" : "cpu")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(LingoTheme.accent)
                    Text("Read · Write · Understand").font(.system(size: 10)).foregroundStyle(.secondary)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(LingoTheme.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                nav(.settings).padding(.top, 8)
            }.padding(14).frame(width: 210).background(Color(nsColor: .windowBackgroundColor))
            Divider().opacity(0.5)
            VStack(spacing: 0) {
                HStack {
                    if state.mainPane != .home {
                        Button { state.mainPane = .home } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).help("返回工作台")
                    }
                    Text(state.mainPane.title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Circle().fill(Color.green).frame(width: 5, height: 5)
                    Text("菜单栏已就绪").font(.system(size: 11)).foregroundStyle(.secondary)
                    Divider().frame(height: 12).padding(.horizontal, 8)
                    Button {
                        settings.showCapsule = true
                        MainWindowController.shared.hide()
                    } label: { Label("收起到胶囊", systemImage: "capsule") }
                    .buttonStyle(.borderless).font(.system(size: 11))
                    Text("LingoOS 2.0").font(.system(size: 11)).foregroundStyle(.tertiary)
                }.padding(.horizontal, 28).frame(height: 54)
                Divider().opacity(0.45)
                if let error = state.contextError {
                    HStack {
                        Label(error, systemImage: "exclamationmark.triangle").font(.callout)
                        Spacer()
                        Button("关闭") { state.contextError = nil }
                    }.padding(14).foregroundStyle(.orange).background(Color.orange.opacity(0.06))
                }
                Group {
                    switch state.mainPane {
                    case .home: HomePane()
                    case .editor: TextWorkspacePane()
                    case .screen: ScreenWorkspacePane()
                    case .translate: TranslatePane()
                    case .websites: WebsitesPane()
                    case .documents: DocumentsPane()
                    case .live: LivePane()
                    case .ai: AIPane(model: aiAssistant)
                    case .settings: SettingsPane()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.background(LingoTheme.canvas)
        }.frame(minWidth: 1000, minHeight: 650).tint(LingoTheme.accent)
    }
    private func nav(_ pane: AppState.MainPane) -> some View {
        Button { state.mainPane = pane } label: {
            HStack(spacing: 12) {
                Image(systemName: pane.icon).font(.system(size: 14)).frame(width: 20)
                Text(pane.title).font(.system(size: 12, weight: state.mainPane == pane ? .semibold : .regular))
                Spacer()
                if state.mainPane == pane { RoundedRectangle(cornerRadius: 2).fill(LingoTheme.accent).frame(width: 3, height: 14) }
            }.padding(.horizontal, 12).frame(height: 40)
                .foregroundStyle(state.mainPane == pane ? LingoTheme.accent : .secondary)
                .background(state.mainPane == pane ? LingoTheme.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

enum LingoTheme {
    static let accent = Color(red: 0.35, green: 0.34, blue: 0.91)
    static let canvas = Color(nsColor: .controlBackgroundColor)
    static let gradient = LinearGradient(colors: [Color(red: 0.64, green: 0.39, blue: 0.98), Color(red: 0.26, green: 0.44, blue: 0.99)], startPoint: .topLeading, endPoint: .bottomTrailing)
}
struct LingoMark: View {
    var size: CGFloat = 44
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.31).fill(LingoTheme.gradient)
            .overlay(Image(systemName: "at").font(.system(size: size * 0.65, weight: .medium)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}
struct WorkspaceHeading: View {
    let eyebrow: String; let title: String; let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow).font(.system(size: 10, weight: .semibold)).tracking(2).foregroundStyle(LingoTheme.accent)
            Text(title).font(.system(size: 28, weight: .bold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension View {
    func lingoCard() -> some View {
        self.padding(20).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.055)))
    }
}
