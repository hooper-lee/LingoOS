import SwiftUI

@MainActor
final class SelectionToolbarModel: ObservableObject {
    @Published var editable = false
    @Published var appName = ""
    @Published var pinned = false
}

struct SelectionToolbarView: View {
    @ObservedObject var model: SelectionToolbarModel
    var onAction: (SelectionAction) -> Void
    var onClose: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                VStack(spacing: 3) {
                    ForEach(0..<3) { _ in
                        HStack(spacing: 3) {
                            Circle().frame(width: 2.5, height: 2.5)
                            Circle().frame(width: 2.5, height: 2.5)
                        }
                    }
                }.foregroundStyle(.secondary).allowsHitTesting(false)
                FloatingPanelDragHandle(onDrag: { model.pinned = true })
            }.frame(width: 18, height: 30).help("拖动以固定工具条")
            LingoMark(size: 23).help(model.appName)
            Divider().frame(height: 22).padding(.horizontal, 5)
            ForEach(SelectionAction.available(editable: model.editable)) { action in
                Button { onAction(action) } label: {
                    Label(action.rawValue, systemImage: action.icon)
                        .font(.system(size: 12)).padding(.horizontal, 7).frame(height: 32)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(action == .replace ? "生成译文，确认后替换原选区" : action.rawValue)
            }
            if model.pinned {
                Button { model.pinned = false } label: { Image(systemName: "pin.fill").foregroundStyle(.blue) }
                    .buttonStyle(.plain).help("取消固定")
            }
            Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 10)).frame(width: 22, height: 30) }
                .buttonStyle(.plain).help("关闭工具条")
        }.padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: 46)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
    }
}
