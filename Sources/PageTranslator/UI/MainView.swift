import SwiftUI

/// Native macOS workspace using NavigationSplitView + unified toolbar.
struct MainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var aiAssistant = AIAssistantModel.shared
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var paneSelection: Binding<AppState.MainPane?> {
        Binding(
            get: { state.mainPane },
            set: { if let pane = $0 { state.mainPane = pane } }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 250)
        } detail: {
            detailContent
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .background(LingoTheme.canvas)
                .navigationTitle(state.mainPane.title)
                .toolbar {
                    ToolbarItemGroup(placement: .automatic) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                            Text(activeLLMDisplayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.05), in: Capsule())

                        Button {
                            settings.showCapsule = true
                            MainWindowController.shared.hide()
                        } label: {
                            Label("收起到胶囊", systemImage: "pip.enter")
                        }
                        .help("隐藏主窗口并显示桌面胶囊")
                    }
                }
        }
        .frame(minWidth: 780, minHeight: 540)
        .sheet(isPresented: $state.showOnboarding) {
            OnboardingView()
                .environmentObject(state)
                .environmentObject(settings)
        }
    }

    private var sidebar: some View {
        List(selection: paneSelection) {
            Section("工作区") {
                sidebarRow(.home)
                sidebarRow(.editor)
                sidebarRow(.websites)
                sidebarRow(.documents)
                sidebarRow(.screen)
            }
            Section("智能与实时") {
                sidebarRow(.ai)
                sidebarRow(.live)
                if state.page != nil || state.busy || state.phase == .failed || state.mainPane == .translate {
                    sidebarRow(.translate)
                }
            }
            Section("应用") {
                sidebarRow(.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Divider()
                HStack(spacing: 8) {
                    LingoMark(size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("LingoOS")
                            .font(.subheadline.weight(.semibold))
                        Text(activeLLMDisplayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    private var activeLLMDisplayName: String {
        let model = settings.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? "LLM 未配置" : model
    }

    private func sidebarRow(_ pane: AppState.MainPane) -> some View {
        Label(pane.title, systemImage: pane.icon)
            .tag(pane)
    }

    private var detailContent: some View {
        VStack(spacing: 0) {
            if let error = state.contextError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.primary)
                    Spacer()
                    Button("关闭") { state.contextError = nil }
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(0.10))
                Divider()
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
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
    }
}
