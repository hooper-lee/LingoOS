import AppKit
import AVFoundation
import QuartzCore
import SwiftUI

/// A small desktop pet at rest. Clicking the alien expands the complete quick-action capsule.
struct CapsuleView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var quick = QuickActionStatus.shared
    @ObservedObject private var target = TargetMonitor.shared
    @ObservedObject private var reader = OfficeReadingController.shared
    @ObservedObject private var capsule = CapsuleController.shared
    @ObservedObject private var realtime = RealtimeVoiceController.shared

    private var busy: Bool { quick.busy || state.busy }
    private var status: String { state.busy ? state.capsuleStatusText : quick.title }

    var body: some View {
        Group {
            if state.capsuleExpanded {
                expandedCapsule
            } else if settings.capsuleStyle == .pill {
                CapsulePillCompact(
                    appName: target.appName,
                    kind: target.kind,
                    contextTitle: target.contextTitle,
                    busy: busy,
                    phase: quick.phase
                ) {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                        state.capsuleExpanded = true
                    }
                }
            } else {
                AlienPetCompact(appName: target.appName, contextTitle: target.contextTitle,
                                busy: busy, walking: capsule.petWalking, phase: quick.phase) {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                        state.capsuleExpanded = true
                    }
                }
            }
        }
        .frame(width: state.capsuleExpanded ? CapsuleController.expandedSize.width : CapsuleController.currentCompactSize.width,
               height: state.capsuleExpanded ? CapsuleController.expandedSize.height : CapsuleController.currentCompactSize.height)
        .tint(LingoTheme.accent)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: state.capsuleExpanded)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: settings.capsuleStyle)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: settings.capsuleDockEdge)
    }

    private var expandedCapsule: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Group {
                    if settings.capsuleStyle == .pill {
                        LingoMark(size: 24)
                            .frame(width: 26, height: 30)
                    } else {
                        AlienPetArtwork()
                            .frame(width: 26, height: 30)
                    }
                }
                .overlay(FloatingPanelDragHandle(onDrag: { CapsuleController.shared.clampToVisibleScreen() }))
                .help("拖动面板")
                VStack(alignment: .leading, spacing: 1) {
                    Text(busy ? "Lingo 正在工作" : (target.appName.isEmpty ? "LingoOS" : target.appName))
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(busy ? status : target.contextTitle)
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(minWidth: 72, maxWidth: .infinity, alignment: .leading)
                .overlay(FloatingPanelDragHandle(onDrag: { CapsuleController.shared.clampToVisibleScreen() }))
                .help("按住标题栏拖动面板")
                primaryAction(target.kind == .document && reader.isRunning ? "阅读控制条" : target.translateTitle,
                              hint: "翻译：" + target.contextTitle,
                              allowWhileBusy: target.kind == .document && reader.isRunning,
                              run: LingoActions.contextualTranslation)
                primaryAction("总结", hint: target.summaryTitle, run: LingoActions.contextualSummary)
                Button {
                    PetVoiceSpeaker.shared.stop()
                    realtime.toggle()
                } label: {
                    Image(systemName: realtime.isActive ? "stop.fill" : "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(realtime.isActive ? Color.white : LingoTheme.accent)
                        .frame(width: 24, height: 24)
                        .background(realtime.isActive ? Color.red : LingoTheme.accent.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .help(realtime.actionTitle)
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        state.capsuleExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(MacIconButtonStyle(size: 24))
                .help(settings.capsuleStyle == .pill ? "收起为极简胶囊" : "收起为外星人宠物")
                .accessibilityLabel(settings.capsuleStyle == .pill ? "收起为极简胶囊" : "收起为外星人宠物")
            }
            .padding(.horizontal, 10)
            .frame(height: 46)

            Divider().padding(.horizontal, 12)
            Text(target.contextTitle)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.top, 9).help(target.contextTitle)
            HStack(spacing: 6) {
                action("划词", icon: "character.cursor.ibeam", hint: "打开选区工具条", run: LingoActions.selection)
                action("输入", icon: "square.and.pencil", hint: "翻译当前输入框的内容", run: LingoActions.writing)
                action("截图", icon: "viewfinder", hint: "框选屏幕区域并翻译", run: LingoActions.ocr)
                Divider().frame(height: 18)
                Button { MainWindowController.shared.show(pane: .home) } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(MacIconButtonStyle(size: 28))
                .help("打开完整工作台")
                .accessibilityLabel("打开完整工作台")
            }.padding(.horizontal, 12).frame(height: 42)
            Divider().padding(.horizontal, 12)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    petStatusIcon
                    Text(status).font(.caption.weight(.semibold)).lineLimit(1)
                }
                if target.kind == .web {
                    HStack {
                        Text("译文直接显示在原网页").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button("还原网页", action: LingoActions.restoreWeb)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(busy)
                    }
                }
                if target.kind == .document {
                    HStack {
                        Button("总结文档", action: LingoActions.contextualSummary)
                        Spacer()
                        Button("导出整份译本", action: LingoActions.exportCurrentDocument)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(busy)
                }
                ScrollView {
                    if realtime.hasActivity {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Image(systemName: realtime.isActive ? "waveform" : "bubble.left.and.bubble.right")
                                    .foregroundStyle(realtime.errorMessage == nil ? Color.accentColor : Color.orange)
                                Text(realtime.statusTitle).font(.caption.weight(.semibold))
                            }
                            ForEach(realtime.messages.suffix(4)) { message in
                                Text((message.role == .user ? "你：" : "Lingo：") + message.text)
                                    .font(.caption)
                                    .foregroundStyle(message.role == .user ? .secondary : .primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !realtime.userTranscript.isEmpty {
                                Text("你：" + realtime.userTranscript).font(.caption).foregroundStyle(.secondary)
                            }
                            if !realtime.assistantTranscript.isEmpty {
                                Text("Lingo：" + realtime.assistantTranscript).font(.caption)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(quick.result.isEmpty ? quick.detail : quick.result)
                            .font(.callout)
                            .foregroundStyle(quick.phase == .failed ? .orange : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(minHeight: 56, maxHeight: .infinity)
                HStack {
                    if realtime.hasActivity {
                        Button(realtime.actionTitle) { realtime.toggle() }
                        if !realtime.isActive { Button("清空") { realtime.clearConversation() } }
                        if realtime.errorMessage != nil {
                            Button("打开语音设置") { MainWindowController.shared.show(pane: .settings) }
                        }
                    } else if !quick.result.isEmpty {
                        CopyActionButton(title: "复制结果", style: .hoverChip, font: .caption) {
                            quick.result
                        }
                        if quick.canReopen { Button(quick.reopenTitle) { quick.showResult() } }
                    } else {
                        Text(busy ? "完成后可在这里查看结果" : "操作直接作用于当前内容")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if state.busy { Button("取消") { state.cancel() } }
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            }.padding(12).frame(maxHeight: .infinity)
        }
        .floatingPanelShell(cornerRadius: 16)
    }

    @ViewBuilder private var petStatusIcon: some View {
        if busy {
            ProgressView().controlSize(.mini)
        } else if quick.phase == .failed {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else if quick.phase == .ready {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
        }
    }

    private func primaryAction(_ title: String, hint: String, allowWhileBusy: Bool = false,
                               run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.caption.weight(.medium)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).frame(height: 26)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(MacHoverButtonStyle(cornerRadius: 13))
        .disabled(busy && !allowWhileBusy)
        .opacity(busy && !allowWhileBusy ? 0.45 : 1)
        .help(hint)
    }

    private func action(_ title: String, icon: String, hint: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.caption)
                .frame(maxWidth: .infinity).frame(height: 28)
        }
        .buttonStyle(MacHoverButtonStyle(cornerRadius: 6))
        .disabled(busy).help(hint)
        .accessibilityLabel(title + "翻译")
    }
}

private func edgeDockOpenPath(in rect: CGRect, dockEdge: CapsuleDockEdge,
                              filletX: CGFloat = 18, filletY: CGFloat = 22, outerRadius: CGFloat = 22) -> Path {
    let k: CGFloat = 0.55228475
    let fx = min(filletX, rect.width * 0.42)
    let fy = min(filletY, rect.height * 0.22)
    let rOut = min(outerRadius, rect.width - fx, (rect.height - fy * 2) * 0.45)

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let mappedX = dockEdge == .trailing ? rect.minX + x : rect.maxX - x
        return CGPoint(x: mappedX, y: rect.minY + y)
    }

    let w = rect.width
    let h = rect.height
    var path = Path()
    // Start at top tip flush with screen edge, tangent vertical going down.
    path.move(to: pt(w, 0))
    // Concave top fillet into the tab body.
    path.addCurve(
        to: pt(w - fx, fy),
        control1: pt(w, fy * k),
        control2: pt(w - fx * (1 - k), fy)
    )
    // Short horizontal bridge + convex outer top corner.
    path.addLine(to: pt(rOut, fy))
    path.addCurve(
        to: pt(0, fy + rOut),
        control1: pt(rOut * (1 - k), fy),
        control2: pt(0, fy + rOut * (1 - k))
    )
    // Straight inward edge.
    path.addLine(to: pt(0, h - fy - rOut))
    // Convex outer bottom corner + horizontal bridge.
    path.addCurve(
        to: pt(rOut, h - fy),
        control1: pt(0, h - fy - rOut * (1 - k)),
        control2: pt(rOut * (1 - k), h - fy)
    )
    path.addLine(to: pt(w - fx, h - fy))
    // Concave bottom fillet back out to screen edge.
    path.addCurve(
        to: pt(w, h),
        control1: pt(w - fx * (1 - k), h - fy),
        control2: pt(w, h - fy * k)
    )
    return path
}

private struct EdgeDockTabShape: Shape {
    let dockEdge: CapsuleDockEdge
    var filletX: CGFloat = 18
    var filletY: CGFloat = 22
    var outerRadius: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        var path = edgeDockOpenPath(in: rect, dockEdge: dockEdge, filletX: filletX, filletY: filletY, outerRadius: outerRadius)
        path.closeSubpath()
        return path
    }
}

private struct EdgeDockBorderPath: Shape {
    let dockEdge: CapsuleDockEdge
    var filletX: CGFloat = 18
    var filletY: CGFloat = 22
    var outerRadius: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        edgeDockOpenPath(in: rect, dockEdge: dockEdge, filletX: filletX, filletY: filletY, outerRadius: outerRadius)
    }
}

private struct EdgeDockInteractionHandle: NSViewRepresentable {
    var dockEdge: CapsuleDockEdge
    var translateTooltip: String
    var voiceTooltip: String
    var expandTooltip: String
    var bodyTooltip: String
    var onHoverZone: (EdgeDockZone) -> Void

    func makeNSView(context: Context) -> EdgeDockInteractionView {
        let view = EdgeDockInteractionView()
        view.wantsLayer = true
        sync(view)
        return view
    }

    func updateNSView(_ nsView: EdgeDockInteractionView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: EdgeDockInteractionView) {
        let edgeChanged = view.dockEdge != dockEdge
        view.dockEdge = dockEdge
        view.translateTooltip = translateTooltip
        view.voiceTooltip = voiceTooltip
        view.expandTooltip = expandTooltip
        view.bodyTooltip = bodyTooltip
        view.onHoverZone = onHoverZone
        if edgeChanged {
            view.updateHitRegionPath()
            view.window?.invalidateCursorRects(for: view)
        }
    }
}

private final class EdgeDockInteractionView: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    var dockEdge: CapsuleDockEdge = .trailing
    var translateTooltip = ""
    var voiceTooltip = ""
    var expandTooltip = ""
    var bodyTooltip = ""
    var onHoverZone: (EdgeDockZone) -> Void = { _ in }

    private var tracking: NSTrackingArea?
    private var hoveredZone: EdgeDockZone = .none
    private let hitRegionLayer: CAShapeLayer = {
        let shape = CAShapeLayer()
        shape.fillColor = NSColor.white.withAlphaComponent(0.01).cgColor
        return shape
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(hitRegionLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateHitRegionPath()
    }

    func updateHitRegionPath() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if hitRegionLayer.superlayer == nil {
            wantsLayer = true
            layer?.addSublayer(hitRegionLayer)
        }
        hitRegionLayer.frame = bounds
        hitRegionLayer.path = EdgeDockTabShape(dockEdge: dockEdge).path(in: bounds).cgPath
    }

    private var iconCenterX: CGFloat {
        bounds.midX + (dockEdge == .trailing ? 2 : -2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        let cx = iconCenterX
        addCursorRect(NSRect(x: cx - 18, y: 48, width: 36, height: 36), cursor: .pointingHand)
        addCursorRect(NSRect(x: cx - 18, y: 92, width: 36, height: 36), cursor: .pointingHand)
        addCursorRect(NSRect(x: cx - 16, y: 135, width: 32, height: 32), cursor: .pointingHand)
    }

    private func tooltip(for zone: EdgeDockZone) -> String? {
        switch zone {
        case .none: return nil
        case .body: return bodyTooltip
        case .translate: return translateTooltip
        case .voice: return voiceTooltip
        case .expand: return expandTooltip
        }
    }

    private func updateHover(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let zone = CapsuleController.pillZone(localPoint: point, dockEdge: dockEdge)
        if zone != hoveredZone {
            hoveredZone = zone
            onHoverZone(zone)
        }
        toolTip = tooltip(for: zone)
        switch zone {
        case .body:
            NSCursor.openHand.set()
        case .translate, .voice, .expand:
            NSCursor.pointingHand.set()
        case .none:
            NSCursor.arrow.set()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredZone != .none {
            hoveredZone = .none
            onHoverZone(.none)
        }
        toolTip = nil
        NSCursor.arrow.set()
    }
}

private struct CapsulePillCompact: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var realtime = RealtimeVoiceController.shared
    @ObservedObject private var target = TargetMonitor.shared
    @ObservedObject private var capsule = CapsuleController.shared
    let appName: String
    let kind: TargetMonitor.Kind
    let contextTitle: String
    let busy: Bool
    let phase: QuickActionStatus.Phase
    let onOpen: () -> Void

    @State private var hoverZone: EdgeDockZone = .none

    private static let tabWidth = CapsuleController.pillTabWidth
    private static let shadowGutter = CapsuleController.pillShadowGutter

    private var dockEdge: CapsuleDockEdge { settings.capsuleDockEdge }
    private var isDropTargeted: Bool { capsule.isFileDropTargeted }

    private var dotColor: Color? {
        guard !busy else { return nil }
        switch phase {
        case .ready: return .green
        case .failed: return .orange
        default: return nil
        }
    }

    private func snapToEdge() {
        CapsuleController.shared.snapPillToScreenEdge(animated: true)
    }

    private var tabVisuals: some View {
        let shape = EdgeDockTabShape(dockEdge: dockEdge)
        let border = EdgeDockBorderPath(dockEdge: dockEdge)
        let tabHeight = CapsuleController.pillSize.height
        let iconOffsetX: CGFloat = dockEdge == .trailing ? 2 : -2
        let anyHovered = hoverZone != .none

        return ZStack {
            if isDropTargeted {
                VStack(spacing: 5) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(LingoTheme.accent)
                    Text("松手\n翻译")
                        .font(.system(size: 10, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(LingoTheme.accent)
                }
                .offset(x: iconOffsetX)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            } else {
                VStack(spacing: 0) {
                    ZStack {
                        Capsule()
                            .fill(Color.primary.opacity(hoverZone == .body ? 0.42 : 0.18))
                            .frame(width: 16, height: 3.5)
                            .offset(x: iconOffsetX, y: 11)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)

                    ZStack {
                        let translateHovered = hoverZone == .translate
                        ZStack(alignment: .bottomTrailing) {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.25, green: 0.56, blue: 1.0), Color(red: 0.29, green: 0.36, blue: 0.96)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 34, height: 34)
                                .overlay {
                                    if busy {
                                        ProgressView()
                                            .controlSize(.small)
                                            .colorScheme(.dark)
                                    } else {
                                        Image(systemName: "translate")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(translateHovered ? 0.55 : 0), lineWidth: 1.5)
                                )
                                .shadow(color: LingoTheme.accent.opacity(translateHovered ? 0.45 : 0.22), radius: translateHovered ? 5 : 4, y: 1.5)
                            if let dotColor {
                                Circle()
                                    .fill(dotColor)
                                    .frame(width: 8, height: 8)
                                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.25))
                                    .offset(x: 1, y: 1)
                            }
                        }
                        .scaleEffect(translateHovered ? 1.08 : 1.0)
                        .offset(x: iconOffsetX)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)

                    ZStack {
                        let voiceHovered = hoverZone == .voice
                        Circle()
                            .fill(
                                realtime.isActive
                                    ? LinearGradient(colors: [Color.red, Color(red: 0.85, green: 0.18, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    : LinearGradient(colors: [Color(red: 0.56, green: 0.34, blue: 0.98), Color(red: 0.42, green: 0.24, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                            .frame(width: 34, height: 34)
                            .overlay {
                                Image(systemName: realtime.isActive ? "stop.fill" : "mic.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(voiceHovered ? 0.55 : 0), lineWidth: 1.5)
                            )
                            .shadow(color: (realtime.isActive ? Color.red : Color(red: 0.48, green: 0.28, blue: 0.95)).opacity(voiceHovered ? 0.46 : 0.22), radius: voiceHovered ? 5 : 4, y: 1.5)
                            .scaleEffect(voiceHovered ? 1.08 : 1.0)
                            .offset(x: iconOffsetX)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)

                    ZStack {
                        let expandHovered = hoverZone == .expand
                        Circle()
                            .fill(expandHovered ? Color.primary.opacity(0.12) : Color.clear)
                            .frame(width: 30, height: 30)
                            .overlay {
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(expandHovered ? .primary : .secondary)
                            }
                            .scaleEffect(expandHovered ? 1.08 : 1.0)
                            .offset(x: iconOffsetX)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)

                    ZStack {
                        if hoverZone == .body {
                            Capsule()
                                .fill(Color.primary.opacity(0.24))
                                .frame(width: 14, height: 3)
                                .offset(x: iconOffsetX, y: -11)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                }
            }
        }
        .frame(width: Self.tabWidth, height: tabHeight)
        .background(
            ZStack {
                shape.fill(.regularMaterial)
                shape.fill(Color(nsColor: .windowBackgroundColor).opacity(anyHovered ? 0.88 : 0.78))
                if isDropTargeted {
                    shape.fill(LingoTheme.accent.opacity(0.14))
                } else if hoverZone == .body {
                    shape.fill(Color.primary.opacity(0.035))
                }
            }
        )
        .clipShape(shape)
        .overlay(
            border
                .stroke(
                    isDropTargeted
                        ? LingoTheme.accent
                        : Color(nsColor: .separatorColor).opacity(anyHovered ? 0.62 : 0.30),
                    style: StrokeStyle(
                        lineWidth: isDropTargeted ? 2.0 : (anyHovered ? 1.0 : 0.75),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
        )
        .shadow(
            color: (isDropTargeted ? LingoTheme.accent : Color.black).opacity(isDropTargeted ? 0.28 : (anyHovered ? 0.18 : 0.10)),
            radius: isDropTargeted ? 7 : 5,
            x: dockEdge == .trailing ? -2 : 2,
            y: 1
        )
    }

    private var tabBody: some View {
        let tabHeight = CapsuleController.pillSize.height
        let contextName = contextTitle.isEmpty ? appName : contextTitle

        return ZStack {
            tabVisuals

            EdgeDockInteractionHandle(
                dockEdge: dockEdge,
                translateTooltip: "\(target.translateTitle)（\(contextName.isEmpty ? "当前窗口" : contextName)）· 支持拖入文件翻译",
                voiceTooltip: "\(realtime.actionTitle) · 空白处可拖动贴边",
                expandTooltip: "展开 LingoOS 快捷面板（总结、划词、输入、截图）",
                bodyTooltip: "按住拖动可吸附屏幕左/右侧 · 也可直接拖入文档/图片翻译",
                onHoverZone: { zone in
                    withAnimation(.easeOut(duration: 0.12)) { hoverZone = zone }
                }
            )
            .frame(width: Self.tabWidth, height: tabHeight)
        }
        .frame(width: Self.tabWidth, height: tabHeight)
    }

    var body: some View {
        HStack(spacing: 0) {
            if dockEdge == .trailing {
                Color.clear.frame(width: Self.shadowGutter)
                tabBody
            } else {
                tabBody
                Color.clear.frame(width: Self.shadowGutter)
            }
        }
        .frame(width: CapsuleController.pillSize.width, height: CapsuleController.pillSize.height)
        .opacity(hoverZone != .none || isDropTargeted || busy || realtime.isActive ? 1.0 : 0.94)
    }
}

private struct AlienPetCompact: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var capsule = CapsuleController.shared
    @ObservedObject private var realtime = RealtimeVoiceController.shared
    let appName: String
    let contextTitle: String
    let busy: Bool
    let walking: Bool
    let phase: QuickActionStatus.Phase
    let onOpen: () -> Void

    @State private var hovered = false
    @State private var floatUp = false
    @State private var blink = false
    @State private var look = CGPoint.zero
    @State private var ringRotation = 0.0
    @State private var walkSwing = false
    @State private var deskTurned = false
    @State private var deskImpact = false
    @State private var deskMotionTask: Task<Void, Never>?
    @State private var tapped = false
    @State private var bubbleText = "正在观察前台应用…"
    @State private var speaking = false
    @State private var lastInteraction = Date()
    @State private var chatterIndex = 0
    @State private var responseIndex = 0
    @State private var bubbleResetTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            bubble
                .frame(width: 176, height: 58)
                .position(x: 170, y: 33)

            ZStack {
                Circle()
                    .stroke(statusColor.opacity(busy ? 0.88 : hovered ? 0.55 : 0),
                            style: StrokeStyle(lineWidth: busy ? 3 : 1.5, lineCap: .round,
                                               dash: busy ? [8, 7] : []))
                    .frame(width: hovered ? 80 : 76, height: hovered ? 80 : 76)
                    .rotationEffect(.degrees(ringRotation))
                    .opacity(capsule.petDeskPose ? 0 : 1)
                AlienPetArtwork(sideProfile: capsule.petDeskPose && deskTurned)
                    .frame(width: hovered ? 76 : 72, height: hovered ? 86 : 82)
                    .scaleEffect(capsule.petDeskPose ? 0.91 : (tapped ? 1.10 : (floatUp ? 1.018 : 0.985)))
                    .offset(x: capsule.petDeskPose ? (deskImpact ? 7 : -4) : look.x * 2.2,
                            y: capsule.petDeskPose ? (deskImpact ? -18 : 10) : (floatUp ? -1.5 : 1.2) - look.y * 1.3)
                    .rotation3DEffect(.degrees(capsule.petDeskPose ? 5 : -look.y * 5), axis: (x: 1, y: 0, z: 0))
                    .rotation3DEffect(.degrees(capsule.petDeskPose ? 0 : look.x * 6), axis: (x: 0, y: 1, z: 0), perspective: 0.54)
                    .rotationEffect(.degrees(capsule.petDeskPose ? -5 : (walking ? (walkSwing ? 3.2 : -3.2) : 0)), anchor: .bottom)
                    .shadow(color: .white.opacity(0.72), radius: 3)
                    .shadow(color: statusColor.opacity(hovered || busy ? 0.48 : 0), radius: hovered ? 8 : 5)
                    .shadow(color: .black.opacity(hovered ? 0.30 : 0.20), radius: hovered ? 6 : 4, y: 3)
                    .overlay(alignment: .center) {
                        if blink && !capsule.petDeskPose {
                            HStack(spacing: 4) {
                                Capsule().fill(Color.black).frame(width: 12, height: 5)
                                Capsule().fill(Color.black).frame(width: 12, height: 5)
                            }.offset(y: -6)
                        }
                    }
                if capsule.petDeskPose {
                    PetDeskProp(impact: deskImpact)
                        .offset(x: 5, y: -25)
                        .transition(.scale(scale: 0.84, anchor: .trailing).combined(with: .opacity))
                }
                statusBadge.offset(x: 25, y: -25)
                PetDragSurface(
                    onHover: { inside in
                        if inside { markInteraction() }
                        CapsuleController.shared.setPetHovered(inside)
                        withAnimation(.easeOut(duration: 0.16)) { hovered = inside }
                        if !inside { withAnimation(.easeOut(duration: 0.18)) { look = .zero } }
                    },
                    onMove: { point in
                        withAnimation(.easeOut(duration: 0.10)) { look = point }
                    })
                    .frame(width: 88, height: 98)
            }
            .frame(width: 92, height: 104)
            .position(x: 48, y: 68)
        }
        .frame(width: CapsuleController.compactSize.width, height: CapsuleController.compactSize.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LingoOS 外星人宠物。拖动宠物移动；点击应用气泡打开翻译。")
        .onAppear {
            withAnimation(.easeInOut(duration: busy ? 0.75 : 1.8).repeatForever(autoreverses: true)) {
                floatUp = true
            }
            if busy {
                withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                    ringRotation = 360
                }
            }
        }
        .onChange(of: busy) { _, working in
            ringRotation = 0
            if working {
                markInteraction()
                withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                    ringRotation = 360
                }
            }
        }
        .onChange(of: walking) { _, moving in
            if moving {
                walkSwing = false
                withAnimation(.easeInOut(duration: 0.26).repeatForever(autoreverses: true)) {
                    walkSwing = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.16)) { walkSwing = false }
            }
        }
        .onChange(of: capsule.petDeskPose) { _, active in
            deskMotionTask?.cancel()
            if active {
                playDeskCollision()
            } else {
                withAnimation(.easeOut(duration: 0.28)) {
                    deskTurned = false
                    deskImpact = false
                }
            }
        }
        .onChange(of: capsule.petTapSequence) { _, _ in
            markInteraction()
            react()
            guard !realtime.isActive else { return }
            let line = settings.petPersona.response(appName: appName, index: responseIndex)
            responseIndex += 1
            showSpeech(line, speakAloud: true)
        }
        .task(id: appName) {
            markInteraction()
            let name = appName.isEmpty ? "当前内容" : appName
            showSpeech("发现 \(name)", speakAloud: false, duration: 1.4)
        }
        .task(id: chatterTaskID) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, settings.petChatter, !busy, !walking,
                      !realtime.isActive,
                      Date().timeIntervalSince(lastInteraction) >= settings.petChatterDelayMinutes * 60 else { continue }
                let persona = settings.petPersona
                let line = persona.chatter(appName: appName, index: chatterIndex)
                chatterIndex += 1
                lastInteraction = Date()
                showSpeech(line, speakAloud: true)
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 3.0...5.2)))
                guard !Task.isCancelled, !busy else { continue }
                withAnimation(.easeInOut(duration: 0.09)) { blink = true }
                try? await Task.sleep(for: .milliseconds(135))
                withAnimation(.easeInOut(duration: 0.10)) { blink = false }
            }
        }
        .onDisappear {
            bubbleResetTask?.cancel()
            deskMotionTask?.cancel()
            PetVoiceSpeaker.shared.stop()
            CapsuleController.shared.stopDeskPose()
        }
    }

    private var bubble: some View {
        ZStack {
            PetSpeechBubbleShape()
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
            PetSpeechBubbleShape()
                .strokeBorder(statusColor.opacity(bubbleSpeaking ? 0.48 : 0.22), lineWidth: 1)
            HStack(spacing: 6) {
                Circle().fill(realtime.isActive ? Color.red : (bubbleSpeaking ? Color.green : statusColor))
                    .frame(width: 6, height: 6)
                    .scaleEffect(bubbleSpeaking && floatUp ? 1.25 : 0.9)
                Text(displayBubbleText)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(2).truncationMode(.tail).layoutPriority(1)
                Spacer(minLength: 28)
            }
            .padding(.leading, 13).padding(.trailing, 30).padding(.bottom, 8)
            Image(systemName: realtime.isActive ? "stop.fill" : "mic.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(realtime.isActive ? Color.red : LingoTheme.accent)
                .frame(width: 23, height: 23)
                .background(Color.primary.opacity(0.055), in: Circle())
                .offset(x: 68, y: -4)
            PetBubbleClickSurface(onOpen: {
                markInteraction()
                onOpen()
            }, onMic: {
                markInteraction()
                PetVoiceSpeaker.shared.stop()
                realtime.toggle()
            }) { event in
                markInteraction()
                CapsuleController.shared.showPetMenu(for: event)
            }
        }
        .help(contextTitle + " · 点击气泡打开翻译，点击麦克风实时对话")
    }

    // Conversation history belongs in the expanded panel. Once a voice session ends,
    // the compact pet immediately returns to its primary job: showing the frontmost app.
    private var displayBubbleText: String { realtime.isActive ? realtime.bubbleText : bubbleText }
    private var bubbleSpeaking: Bool { realtime.isActive || speaking }

    private var chatterTaskID: String {
        "\(settings.petChatter)-\(settings.petPersona.rawValue)-\(settings.petChatterDelayMinutes)"
    }

    private func markInteraction() {
        lastInteraction = Date()
    }

    private func react() {
        withAnimation(.spring(response: 0.18, dampingFraction: 0.45)) { tapped = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) { tapped = false }
        }
    }

    private func playDeskCollision() {
        deskTurned = false
        deskImpact = false
        deskMotionTask = Task { @MainActor in
            withAnimation(.easeInOut(duration: 0.42)) { deskTurned = true }
            do { try await Task.sleep(for: .milliseconds(470)) } catch { return }
            for _ in 0..<2 {
                withAnimation(.easeIn(duration: 0.16)) { deskImpact = true }
                do { try await Task.sleep(for: .milliseconds(390)) } catch { return }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.42)) { deskImpact = false }
                do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            }
        }
    }

    private func showSpeech(_ line: String, speakAloud: Bool, duration: TimeInterval? = nil) {
        bubbleResetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) {
            speaking = true
            bubbleText = line
        }
        if speakAloud, settings.petVoiceEnabled {
            PetVoiceSpeaker.shared.speak(line)
        }
        let visibleDuration = duration ?? max(4.2, min(8.0, Double(line.count) * 0.18))
        bubbleResetTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(visibleDuration)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                speaking = false
                bubbleText = "\(appName.isEmpty ? "当前内容" : appName) · 打开翻译"
            }
        }
    }

    private var statusColor: Color {
        if busy { return LingoTheme.accent }
        switch phase {
        case .ready: return .green
        case .failed: return .orange
        default: return LingoTheme.accent
        }
    }

    @ViewBuilder private var statusBadge: some View {
        if busy {
            Circle().fill(LingoTheme.accent)
                .frame(width: 17, height: 17)
                .overlay(ProgressView().controlSize(.mini).tint(.white).scaleEffect(0.62))
        } else if phase == .ready {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.palette).foregroundStyle(.white, .green)
                .font(.system(size: 17))
        } else if phase == .failed {
            Image(systemName: "exclamationmark.circle.fill")
                .symbolRenderingMode(.palette).foregroundStyle(.white, .orange)
                .font(.system(size: 17))
        }
    }

}

private struct PetDeskProp: View {
    let impact: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: [Color(red: 0.76, green: 0.57, blue: 0.36),
                                               Color(red: 0.48, green: 0.31, blue: 0.18)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 88, height: 12)
                .overlay(alignment: .bottom) {
                    Capsule().fill(Color.black.opacity(0.38)).frame(height: 2)
                }
                .shadow(color: .black.opacity(0.28), radius: 2, y: 2)
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(red: 0.36, green: 0.23, blue: 0.14))
                .frame(width: 7, height: 35)
                .offset(x: -5, y: 9)
            HStack(spacing: 3) {
                Capsule().fill(Color.orange).frame(width: 2, height: 7).rotationEffect(.degrees(-24))
                Capsule().fill(Color.orange).frame(width: 2, height: 8)
                Capsule().fill(Color.orange).frame(width: 2, height: 7).rotationEffect(.degrees(24))
            }
            .offset(x: -51, y: 12)
            .opacity(impact ? 1 : 0)
            .scaleEffect(impact ? 1 : 0.5, anchor: .bottom)
        }
        .frame(width: 88, height: 44, alignment: .top)
        .offset(y: impact ? -2 : 0)
        .rotationEffect(.degrees(impact ? 2.2 : 0), anchor: .trailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
final class PetVoiceSpeaker {
    static let shared = PetVoiceSpeaker()
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        // Selecting only by locale makes macOS pick Tingting, which is a female voice on
        // many systems. Eddy better matches the compact alien character. Keep locale
        // fallbacks so speech still works when that optional system voice is unavailable.
        utterance.voice = AVSpeechSynthesisVoice(identifier: "com.apple.eloquence.zh-CN.Eddy")
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language == "zh-CN" && $0.name == "Eddy" }
            ?? AVSpeechSynthesisVoice(language: "zh-CN")
            ?? AVSpeechSynthesisVoice(language: "zh-TW")
        utterance.rate = 0.46
        utterance.pitchMultiplier = 0.84
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

private struct PetSpeechBubbleShape: InsettableShape {
    var insetAmount: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX + insetAmount, y: rect.minY + insetAmount,
                          width: rect.width - insetAmount * 2,
                          height: rect.height - 9 - insetAmount * 2)
        var path = Path(roundedRect: body, cornerRadius: 13)
        path.move(to: CGPoint(x: rect.minX + 18, y: body.maxY - 1))
        path.addLine(to: CGPoint(x: rect.minX + 11, y: rect.maxY - insetAmount))
        path.addLine(to: CGPoint(x: rect.minX + 32, y: body.maxY - 1))
        path.closeSubpath()
        return path
    }
    func inset(by amount: CGFloat) -> PetSpeechBubbleShape {
        var copy = self; copy.insetAmount += amount; return copy
    }
}

private struct PetBubbleClickSurface: NSViewRepresentable {
    let onOpen: () -> Void
    let onMic: () -> Void
    let onRightClick: (NSEvent) -> Void
    func makeNSView(context: Context) -> PetBubbleClickNSView {
        let view = PetBubbleClickNSView()
        view.onOpen = onOpen; view.onMic = onMic; view.onRightClick = onRightClick
        return view
    }
    func updateNSView(_ view: PetBubbleClickNSView, context: Context) {
        view.onOpen = onOpen; view.onMic = onMic; view.onRightClick = onRightClick
    }
}

private final class PetBubbleClickNSView: NSView {
    var onOpen: () -> Void = {}
    var onMic: () -> Void = {}
    var onRightClick: (NSEvent) -> Void = { _ in }
    private var pending: DispatchWorkItem?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pending?.cancel() }
    override func mouseUp(with event: NSEvent) {
        pending?.cancel()
        let point = convert(event.locationInWindow, from: nil)
        if point.x >= bounds.maxX - 40 {
            onMic()
            return
        }
        if event.clickCount >= 2 {
            onOpen()
        } else {
            let work = DispatchWorkItem { [weak self] in self?.onOpen() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + min(0.28, NSEvent.doubleClickInterval), execute: work)
        }
    }
    override func rightMouseDown(with event: NSEvent) { pending?.cancel(); onRightClick(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

private struct PetDragSurface: NSViewRepresentable {
    let onHover: (Bool) -> Void
    let onMove: (CGPoint) -> Void

    func makeNSView(context: Context) -> PetDragNSView {
        let view = PetDragNSView()
        // A fully transparent NSView inside a transparent NSPanel can be omitted from the
        // window-server hit region. A practically invisible layer keeps the whole pet body
        // clickable, including the transparent padding around the artwork.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.01).cgColor
        update(view)
        return view
    }
    func updateNSView(_ view: PetDragNSView, context: Context) { update(view) }
    private func update(_ view: PetDragNSView) {
        view.onHover = onHover; view.onMove = onMove
    }
}

private final class PetDragNSView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    var onMove: (CGPoint) -> Void = { _ in }
    private var tracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Drag events are owned by LingoPetPanel so this SwiftUI bridge can be recreated without
    // losing an in-progress or subsequent drag session.
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self, userInfo: nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { onHover(true); updateLook(event) }
    override func mouseExited(with event: NSEvent) { onHover(false); onMove(.zero) }
    override func mouseMoved(with event: NSEvent) { updateLook(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    private func updateLook(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return }
        onMove(CGPoint(x: max(-1, min(1, (point.x - bounds.midX) / (bounds.width / 2))),
                       y: max(-1, min(1, (point.y - bounds.midY) / (bounds.height / 2)))))
    }
}

private struct AlienPetArtwork: View {
    var sideProfile = false

    var body: some View {
        ZStack {
            if let image = AlienPetAsset.image {
                Image(nsImage: image).resizable().scaledToFit()
                    .opacity(sideProfile ? 0 : 1)
            } else {
                Image(systemName: "person.crop.circle").resizable().scaledToFit()
                    .foregroundStyle(.black)
            }
            if let image = AlienPetAsset.sideImage {
                Image(nsImage: image).resizable().scaledToFit()
                    .opacity(sideProfile ? 1 : 0)
            }
        }
        .animation(.easeInOut(duration: 0.32), value: sideProfile)
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

private enum AlienPetAsset {
    static let image: NSImage? = {
        if let bundled = Bundle.main.url(forResource: "AlienPet", withExtension: "png"),
           let image = NSImage(contentsOf: bundled) {
            return image
        }
        let development = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AlienPet.png")
        return NSImage(contentsOf: development)
    }()

    static let sideImage: NSImage? = {
        if let bundled = Bundle.main.url(forResource: "AlienPetSide", withExtension: "png"),
           let image = NSImage(contentsOf: bundled) {
            return image
        }
        let development = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AlienPetSide.png")
        return NSImage(contentsOf: development)
    }()
}
