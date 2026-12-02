import AppKit
import SwiftUI

@MainActor
final class ClipboardHistoryUIState: ObservableObject {
    @Published var selectedCategoryID: String = ClipboardCategory.allID
    @Published var typeFilter: ClipboardTypeFilter = .all
    @Published var searchQuery: String = ""
    @Published var selectedItemID: UUID?
    @Published var isPinned: Bool = false
    @Published var showingAddCategory: Bool = false
    @Published var newCategoryName: String = ""
    @Published var showingShortcuts: Bool = false
}

/// Floating clipboard history manager matching the top category capsule + search/list card layout.
struct ClipboardHistoryView: View {
    @ObservedObject var store: ClipboardHistoryStore
    @ObservedObject var ui: ClipboardHistoryUIState

    let onPaste: (ClipboardItem) -> Void
    let onCopyOnly: (ClipboardItem) -> Void
    let onTranslate: (ClipboardItem) -> Void
    let onExtractOCR: (ClipboardItem) -> Void
    let onSendToAI: (ClipboardItem) -> Void
    let onOpenSettings: () -> Void

    private var visibleItems: [ClipboardItem] {
        store.filteredItems(
            categoryID: ui.selectedCategoryID,
            typeFilter: ui.typeFilter,
            query: ui.searchQuery
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            categoryBar
            mainCard
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Top Floating Category Bar

    private var categoryBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(store.categories.enumerated()), id: \.element.id) { index, category in
                        categoryChip(index: index + 1, category: category)
                    }
                }
                .padding(.vertical, 2)
            }

            Spacer(minLength: 4)

            Button {
                ui.newCategoryName = ""
                ui.showingAddCategory = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.8))
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .help("新建剪贴板分组")
            .popover(isPresented: $ui.showingAddCategory, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("新建剪贴板分组")
                        .font(.subheadline.weight(.semibold))
                    TextField("输入分组名称，例如：常用链接", text: $ui.newCategoryName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .onSubmit { commitNewCategory() }
                    HStack {
                        Spacer()
                        Button("取消") { ui.showingAddCategory = false }
                        Button("添加") { commitNewCategory() }
                            .buttonStyle(.borderedProminent)
                            .disabled(ui.newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(12)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .floatingPanelShell(cornerRadius: 14)
    }

    private func categoryChip(index: Int, category: ClipboardCategory) -> some View {
        let selected = ui.selectedCategoryID == category.id
        return Button {
            ui.selectedCategoryID = category.id
        } label: {
            HStack(spacing: 6) {
                if index <= 9 {
                    Text("\(index)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(selected ? 0.92 : 0.72))
                        )
                }
                Text(category.name)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.09) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !category.isSystem {
                Button("删除「\(category.name)」分组", role: .destructive) {
                    if ui.selectedCategoryID == category.id {
                        ui.selectedCategoryID = ClipboardCategory.allID
                    }
                    store.removeCategory(id: category.id)
                }
            }
        }
    }

    // MARK: - Main Card

    private var mainCard: some View {
        let items = visibleItems
        return VStack(spacing: 0) {
            searchHeader
            Divider().opacity(0.5)

            if items.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(items) { item in
                                itemRow(item, selected: ui.selectedItemID == item.id)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .onChange(of: ui.selectedItemID) { _, newID in
                        if let newID {
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.5)
            footerBar(totalCount: items.count)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .floatingPanelShell(cornerRadius: 16)
    }

    private var searchHeader: some View {
        HStack(spacing: 8) {
            TextField("输入关键词搜索", text: $ui.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .regular))
                .padding(.vertical, 4)

            if !ui.searchQuery.isEmpty {
                Button {
                    ui.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
            }

            Menu {
                ForEach(ClipboardTypeFilter.allCases) { filter in
                    Button {
                        ui.typeFilter = filter
                    } label: {
                        if ui.typeFilter == filter {
                            Label(filter.rawValue, systemImage: "checkmark")
                        } else {
                            Text(filter.rawValue)
                        }
                    }
                }
                Divider()
                Button("清空未置顶历史", role: .destructive) {
                    store.clearUnpinned()
                    ui.selectedItemID = visibleItems.first?.id
                }
            } label: {
                Image(systemName: ui.typeFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(ui.typeFilter == .all ? Color.secondary : Color.accentColor)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("筛选类型或清空未置顶记录")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(MacIconButtonStyle(size: 26))
            .help("快捷键与设置")

            Button {
                ui.isPinned.toggle()
            } label: {
                Image(systemName: ui.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(MacIconButtonStyle(active: ui.isPinned, size: 26))
            .help(ui.isPinned ? "取消固定（点击外部自动收起）" : "固定窗口（不自动收起）")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func itemRow(_ item: ClipboardItem, selected: Bool) -> some View {
        let isTextHighlight = selected && item.kind != .image
        return HStack(alignment: item.kind == .image ? .top : .center, spacing: 10) {
            Image(nsImage: store.appIcon(for: item.sourceAppBundleID))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .padding(.top, item.kind == .image ? 2 : 0)

            if item.kind == .image, let nsImage = store.image(for: item) {
                VStack(alignment: .leading, spacing: 4) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 260, maxHeight: 110, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 0.75)
                        )
                        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                }
                Spacer(minLength: 0)
            } else {
                Text(item.text)
                    .font(.system(size: 14, weight: selected ? .medium : .regular))
                    .foregroundStyle(isTextHighlight ? Color.white : Color.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(isTextHighlight ? Color.white.opacity(0.9) : Color.accentColor)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, item.kind == .image ? 6 : 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    selected
                        ? (item.kind == .image ? Color.accentColor.opacity(0.12) : Color.accentColor)
                        : Color.clear
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            ui.selectedItemID = item.id
            onPaste(item)
        }
        .contextMenu {
            Button("粘贴到当前应用") { onPaste(item) }
            Button("仅复制到剪贴板") { onCopyOnly(item) }
            Divider()
            if item.kind == .image {
                Button("翻译图片文字") { onTranslate(item) }
                Button("提取图片文字 (OCR)") { onExtractOCR(item) }
            } else {
                Button("翻译此内容") { onTranslate(item) }
            }
            Button("发送到 AI 助手") { onSendToAI(item) }
            Divider()
            Button(item.isPinned ? "取消置顶" : "置顶记录") {
                store.togglePin(id: item.id)
            }
            let customCategories = store.categories.filter { !$0.isSystem }
            if !customCategories.isEmpty || item.categoryID != ClipboardCategory.clipboardID {
                Menu("移动到分组") {
                    Button("剪贴板") {
                        store.moveItem(item.id, toCategory: ClipboardCategory.clipboardID)
                    }
                    ForEach(customCategories) { cat in
                        Button(cat.name) {
                            store.moveItem(item.id, toCategory: cat.id)
                        }
                    }
                }
            }
            Divider()
            Button("删除", role: .destructive) {
                store.deleteItem(id: item.id)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(ui.searchQuery.isEmpty ? "暂无剪贴板记录" : "没有找到匹配内容")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(ui.searchQuery.isEmpty ? "复制文字、链接或截图后会自动出现在这里。" : "试试换个关键词，或切换上方分组与类型筛选。")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func footerBar(totalCount: Int) -> some View {
        let selectedCount = visibleItems.contains(where: { $0.id == ui.selectedItemID }) ? 1 : 0
        return HStack {
            Text("已选 \(selectedCount) 项，总共 \(totalCount) 项")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Spacer()

            Button {
                ui.showingShortcuts.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text("快捷键")
                    Image(systemName: "questionmark.circle")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $ui.showingShortcuts, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("剪贴板快捷键")
                        .font(.caption.weight(.semibold))
                    shortcutRow("↑ / ↓", "上下选择记录")
                    shortcutRow("↩ / 单击", "粘贴到当前应用")
                    shortcutRow("⌘C", "仅复制到剪贴板")
                    shortcutRow("⌘T", "翻译当前选中项")
                    shortcutRow("⌘1 ~ 9", "切换顶部分组")
                    shortcutRow("⌘⌫ / ⌫", "删除选中记录")
                    shortcutRow("Esc", "关闭剪贴板浮窗")
                }
                .padding(12)
                .frame(width: 210)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(key)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            Spacer()
            Text(desc)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func commitNewCategory() {
        let name = ui.newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let cat = store.addCategory(name: name) {
            ui.selectedCategoryID = cat.id
        }
        ui.showingAddCategory = false
    }
}
