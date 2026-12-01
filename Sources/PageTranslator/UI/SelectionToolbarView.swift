import SwiftUI

@MainActor
final class SelectionToolbarModel: ObservableObject {
    @Published var editable = false
    @Published var appName = ""
    @Published var pinned = false
    @Published var customActions: [CustomSelectionAction] = []
}

struct SelectionToolbarView: View {
    @ObservedObject var model: SelectionToolbarModel
    var onAction: (SelectionAction) -> Void
    var onCustomAction: (CustomSelectionAction) -> Void = { _ in }
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 3) {
            ZStack {
                VStack(spacing: 2.5) {
                    ForEach(0..<3) { _ in
                        HStack(spacing: 2.5) {
                            Circle().frame(width: 2, height: 2)
                            Circle().frame(width: 2, height: 2)
                        }
                    }
                }
                .foregroundStyle(.tertiary)
                .allowsHitTesting(false)
                FloatingPanelDragHandle(onDrag: { model.pinned = true })
            }
            .frame(width: 14, height: 28)
            .help("拖动以固定工具条")

            LingoMark(size: 20)
                .help(model.appName)

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 4)

            ForEach(SelectionAction.available(editable: model.editable)) { action in
                Button { onAction(action) } label: {
                    Label(action.rawValue, systemImage: action.icon)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .frame(height: 28)
                }
                .buttonStyle(MacHoverButtonStyle(cornerRadius: 6))
                .help(action == .replace ? "生成译文，确认后替换原选区" : action.rawValue)
            }

            if !model.customActions.isEmpty {
                Divider()
                    .frame(height: 18)
                    .padding(.horizontal, 2)

                ForEach(Array(model.customActions.prefix(2))) { custom in
                    Button { onCustomAction(custom) } label: {
                        Label(custom.title, systemImage: custom.icon)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .frame(height: 28)
                    }
                    .buttonStyle(MacHoverButtonStyle(cornerRadius: 6))
                    .help(custom.prompt)
                }

                if model.customActions.count > 2 {
                    Menu {
                        ForEach(Array(model.customActions.dropFirst(2))) { custom in
                            Button { onCustomAction(custom) } label: {
                                Label(custom.title, systemImage: custom.icon)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 26, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("更多自定义 Prompt 动作")
                }
            }

            if model.pinned {
                Button { model.pinned = false } label: {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(active: true, size: 24))
                .help("取消固定")
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(MacIconButtonStyle(size: 24))
            .help("关闭工具条")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .floatingPanelShell(cornerRadius: 12)
    }
}
