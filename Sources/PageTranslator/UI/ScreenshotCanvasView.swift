import AppKit
import SwiftUI

/// Full-screen frozen-backdrop canvas supporting selection creation/move/resize,
/// live markup annotations, mosaic/blur privacy redaction, and inline text entry.
@MainActor
final class ScreenshotCanvasView: NSView, NSTextFieldDelegate {
    enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        func point(in rect: CGRect) -> CGPoint {
            switch self {
            case .topLeft:     return CGPoint(x: rect.minX, y: rect.maxY)
            case .top:         return CGPoint(x: rect.midX, y: rect.maxY)
            case .topRight:    return CGPoint(x: rect.maxX, y: rect.maxY)
            case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
            case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
            case .bottom:      return CGPoint(x: rect.midX, y: rect.minY)
            case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.minY)
            case .left:        return CGPoint(x: rect.minX, y: rect.midY)
            }
        }

        var cursor: NSCursor {
            switch self {
            case .top, .bottom: return .resizeUpDown
            case .left, .right: return .resizeLeftRight
            default: return .crosshair
            }
        }
    }

    private enum DragInteraction {
        case none
        case creatingSelection(origin: CGPoint)
        case movingSelection(offset: CGPoint)
        case resizingSelection(handle: ResizeHandle, anchor: CGRect)
        case drawingAnnotation
    }

    let backdrops: [ScreenBackdrop]
    let overlayOrigin: CGPoint
    let studioState: ScreenshotStudioState

    var onSelectionChanged: ((CGRect, Bool) -> Void)?
    var onQuickConfirm: (() -> Void)?

    private(set) var selectionRect: CGRect = .zero
    private var draftAnnotation: ScreenshotAnnotation?
    private var interaction: DragInteraction = .none
    private var cachedSelectionBase: CGImage?
    private var cachedSelectionRectForBase: CGRect = .zero
    private var cachedFilteredImages: [String: CGImage] = [:]
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint = .zero
    private var trackingArea: NSTrackingArea?
    private var hoverPoint: CGPoint?
    private(set) var toolbarView: NSHostingView<ScreenshotToolbarView>?
    private var lastToolbarTopY: CGFloat?

    var hasActiveTextEditor: Bool { activeTextField != nil }

    var backdropScale: CGFloat {
        let center = selectionRect.width > 1
            ? CGPoint(x: selectionRect.midX + overlayOrigin.x, y: selectionRect.midY + overlayOrigin.y)
            : NSEvent.mouseLocation
        return backdrops.first(where: { $0.frame.contains(center) })?.scale
            ?? backdrops.first?.scale
            ?? window?.backingScaleFactor
            ?? 2.0
    }

    init(frame: CGRect, backdrops: [ScreenBackdrop], overlayOrigin: CGPoint, studioState: ScreenshotStudioState) {
        self.backdrops = backdrops
        self.overlayOrigin = overlayOrigin
        self.studioState = studioState
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func invalidateRenderCacheAndRedraw() {
        cachedFilteredImages.removeAll()
        needsDisplay = true
    }

    func attachToolbar(_ view: NSHostingView<ScreenshotToolbarView>) {
        toolbarView?.removeFromSuperview()
        view.wantsLayer = true
        view.layer?.zPosition = 100
        view.isHidden = true
        addSubview(view)
        toolbarView = view
    }

    func hideToolbar() {
        toolbarView?.isHidden = true
    }

    func setSelectionRectForTesting(_ rect: CGRect) {
        selectionRect = rect
        studioState.hasSelection = rect.width >= 12 && rect.height >= 12
        needsDisplay = true
    }

    func positionToolbar(in visibleScreenLocal: CGRect, preservingTop: Bool, userMoved: Bool) {
        guard let toolbarView, selectionRect.width >= 16, selectionRect.height >= 16 else {
            toolbarView?.isHidden = true
            return
        }
        toolbarView.layoutSubtreeIfNeeded()
        let measured = toolbarView.fittingSize
        let fallbackH: CGFloat = (studioState.activeTool != nil ? 94 : 56) + (studioState.toastMessage != nil ? 30 : 0)
        let size = NSSize(
            width: measured.width >= 420 ? measured.width : 660,
            height: measured.height >= 44 ? measured.height : fallbackH
        )
        let target: CGRect
        if (preservingTop || userMoved), let topY = lastToolbarTopY {
            let currentMinX = toolbarView.frame.width > 10
                ? toolbarView.frame.minX
                : ScreenshotRenderer.toolbarFrame(selectionRect: selectionRect, toolbarSize: size, visible: visibleScreenLocal).minX
            let clampedX = min(max(visibleScreenLocal.minX + 8, currentMinX), max(visibleScreenLocal.minX + 8, visibleScreenLocal.maxX - size.width - 8))
            let clampedY = max(bounds.minY + 8, topY - size.height)
            target = CGRect(origin: CGPoint(x: clampedX, y: clampedY), size: size)
        } else {
            target = ScreenshotRenderer.toolbarFrame(
                selectionRect: selectionRect,
                toolbarSize: size,
                visible: visibleScreenLocal
            )
        }
        toolbarView.frame = target
        toolbarView.isHidden = false
        lastToolbarTopY = target.maxY
    }

    func moveToolbar(by delta: CGSize) {
        guard let toolbarView, !toolbarView.isHidden else { return }
        var frame = toolbarView.frame
        let minX = bounds.minX + 8
        let maxX = max(minX, bounds.maxX - frame.width - 8)
        let minY = bounds.minY + 8
        let maxY = max(minY, bounds.maxY - frame.height - 8)
        frame.origin.x = min(max(frame.origin.x + delta.width, minX), maxX)
        frame.origin.y = min(max(frame.origin.y + delta.height, minY), maxY)
        toolbarView.frame = frame
        lastToolbarTopY = frame.maxY
    }

    func commitActiveTextEditorIfNeeded() {
        guard let field = activeTextField else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.removeFromSuperview()
        activeTextField = nil
        window?.makeFirstResponder(self)
        if !value.isEmpty {
            let ann = ScreenshotAnnotation(
                tool: .text,
                start: activeTextOrigin,
                end: activeTextOrigin,
                color: studioState.currentColor,
                lineWidth: studioState.currentLineWidth,
                fontSize: studioState.currentFontSize,
                text: value
            )
            studioState.commitAnnotation(ann)
            needsDisplay = true
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen desktop backdrop
        for backdrop in backdrops {
            let localFrame = backdrop.frame.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
            if localFrame.intersects(dirtyRect) {
                ctx.draw(backdrop.image, in: localFrame)
            }
        }

        // 2. Dimming mask & hint if no selection yet
        guard selectionRect.width >= 2, selectionRect.height >= 2 else {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.32).cgColor)
            ctx.fill(bounds)
            drawInitialHint(in: ctx)
            return
        }

        // Dim everything outside selectionRect using even-odd fill
        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        maskPath.addRect(selectionRect)
        ctx.saveGState()
        ctx.addPath(maskPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.36).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 3. Annotations inside selection
        var allAnnotations = studioState.annotations
        if let draftAnnotation {
            allAnnotations.append(draftAnnotation)
        }
        if !allAnnotations.isEmpty {
            let needsPrivacy = allAnnotations.contains { $0.tool.usesPrivacyIntensity }
            if needsPrivacy {
                ensureBaseImageCache()
            }
            ScreenshotRenderer.drawAnnotations(
                allAnnotations,
                in: ctx,
                selectionRect: selectionRect,
                baseImage: cachedSelectionBase,
                scale: backdropScale,
                filteredCache: cachedFilteredImages
            )
        }

        // 4. Selection border + 8 handles + dimension badge
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemBlue.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(selectionRect)

        for handle in ResizeHandle.allCases {
            let center = handle.point(in: selectionRect)
            let handleRect = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: handleRect)
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: handleRect)
        }
        ctx.restoreGState()

        drawDimensionBadge(in: ctx)
    }

    private func drawInitialHint(in ctx: CGContext) {
        let hint = "拖拽框选截图区域 · 支持标注、马赛克、贴图、翻译、提字与二维码识别 · Esc 取消" as NSString
        let font = NSFont.systemFont(ofSize: 14, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let textSize = hint.size(withAttributes: attrs)
        let targetScreen = backdrops.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.frame
            ?? backdrops.first?.frame
            ?? bounds.offsetBy(dx: overlayOrigin.x, dy: overlayOrigin.y)
        let localScreen = targetScreen.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
        let pillSize = CGSize(width: textSize.width + 28, height: textSize.height + 16)
        let pillRect = CGRect(
            x: localScreen.midX - pillSize.width / 2,
            y: localScreen.midY - pillSize.height / 2,
            width: pillSize.width,
            height: pillSize.height
        )
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillRect.height / 2, cornerHeight: pillRect.height / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.68).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        hint.draw(
            at: CGPoint(x: pillRect.minX + 14, y: pillRect.minY + 8),
            withAttributes: attrs
        )
    }

    private func drawDimensionBadge(in ctx: CGContext) {
        let label = "\(Int(selectionRect.width.rounded())) x \(Int(selectionRect.height.rounded()))" as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
        ]
        let textSize = label.size(withAttributes: attrs)
        let pillSize = CGSize(width: textSize.width + 16, height: 24)
        var originY = selectionRect.maxY + 8
        if originY + pillSize.height > bounds.maxY - 6 {
            originY = max(selectionRect.minY + 6, selectionRect.maxY - pillSize.height - 6)
        }
        let originX = min(max(selectionRect.minX, bounds.minX + 6), bounds.maxX - pillSize.width - 6)
        let badgeRect = CGRect(x: originX, y: originY, width: pillSize.width, height: pillSize.height)
        let path = CGPath(roundedRect: badgeRect, cornerWidth: 6, cornerHeight: 6, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 6, color: NSColor.black.withAlphaComponent(0.22).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.1).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()

        label.draw(
            at: CGPoint(x: badgeRect.minX + 8, y: badgeRect.minY + (badgeRect.height - textSize.height) / 2),
            withAttributes: attrs
        )
    }

    // MARK: - Mouse & Cursor Handling

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        hoverPoint = pt
        updateCursor(at: pt)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        commitActiveTextEditorIfNeeded()

        if selectionRect.width < 2 || selectionRect.height < 2 {
            interaction = .creatingSelection(origin: pt)
            selectionRect = CGRect(origin: pt, size: .zero)
            invalidateBaseCache()
            onSelectionChanged?(selectionRect, true)
            needsDisplay = true
            return
        }

        if let handle = hitTestHandle(at: pt) {
            let anchor = oppositePoint(for: handle, in: selectionRect)
            interaction = .resizingSelection(handle: handle, anchor: CGRect(origin: anchor, size: .zero))
            onSelectionChanged?(selectionRect, true)
            return
        }

        if selectionRect.contains(pt) {
            if let tool = studioState.activeTool {
                if tool == .text {
                    beginInlineTextEditor(at: pt)
                    return
                }
                if tool == .stepNumber {
                    let ann = ScreenshotAnnotation(
                        tool: .stepNumber,
                        start: pt,
                        end: pt,
                        color: studioState.currentColor,
                        lineWidth: studioState.currentLineWidth,
                        fontSize: studioState.currentFontSize,
                        stepNumber: studioState.nextStepNumber
                    )
                    studioState.commitAnnotation(ann)
                    needsDisplay = true
                    return
                }
                interaction = .drawingAnnotation
                draftAnnotation = ScreenshotAnnotation(
                    tool: tool,
                    start: pt,
                    end: pt,
                    points: tool.usesDragPoints ? [pt] : [],
                    color: studioState.currentColor,
                    lineWidth: studioState.currentLineWidth,
                    fontSize: studioState.currentFontSize,
                    intensity: studioState.currentIntensity
                )
                needsDisplay = true
                return
            }

            if event.clickCount >= 2 {
                onQuickConfirm?()
                return
            }
            interaction = .movingSelection(offset: CGPoint(x: pt.x - selectionRect.minX, y: pt.y - selectionRect.minY))
            NSCursor.closedHand.set()
            onSelectionChanged?(selectionRect, true)
            return
        }

        // Clicking outside without an active tool starts a fresh selection
        if studioState.activeTool == nil {
            studioState.annotations.removeAll()
            studioState.redoStack.removeAll()
            interaction = .creatingSelection(origin: pt)
            selectionRect = CGRect(origin: pt, size: .zero)
            invalidateBaseCache()
            onSelectionChanged?(selectionRect, true)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = clampToBounds(convert(event.locationInWindow, from: nil))

        switch interaction {
        case .creatingSelection(let origin):
            selectionRect = CGRect(
                x: min(origin.x, pt.x),
                y: min(origin.y, pt.y),
                width: abs(pt.x - origin.x),
                height: abs(pt.y - origin.y)
            )
            invalidateBaseCache()
            onSelectionChanged?(selectionRect, true)
            needsDisplay = true

        case .movingSelection(let offset):
            let prev = selectionRect
            let nx = min(max(bounds.minX, pt.x - offset.x), max(bounds.minX, bounds.maxX - prev.width))
            let ny = min(max(bounds.minY, pt.y - offset.y), max(bounds.minY, bounds.maxY - prev.height))
            let dx = nx - prev.minX
            let dy = ny - prev.minY
            selectionRect = CGRect(x: nx, y: ny, width: prev.width, height: prev.height)
            shiftAnnotations(dx: dx, dy: dy)
            invalidateBaseCache()
            onSelectionChanged?(selectionRect, true)
            needsDisplay = true

        case .resizingSelection(let handle, let anchor):
            let fixed = anchor.origin
            var next = selectionRect
            switch handle {
            case .left, .right:
                next.origin.x = min(fixed.x, pt.x)
                next.size.width = abs(pt.x - fixed.x)
            case .top, .bottom:
                next.origin.y = min(fixed.y, pt.y)
                next.size.height = abs(pt.y - fixed.y)
            case .topLeft, .topRight, .bottomLeft, .bottomRight:
                next.origin.x = min(fixed.x, pt.x)
                next.origin.y = min(fixed.y, pt.y)
                next.size.width = abs(pt.x - fixed.x)
                next.size.height = abs(pt.y - fixed.y)
            }
            selectionRect = next
            invalidateBaseCache()
            onSelectionChanged?(selectionRect, true)
            needsDisplay = true

        case .drawingAnnotation:
            guard var draft = draftAnnotation else { return }
            let clamped = clampPoint(pt, to: selectionRect)
            if draft.tool.usesDragPoints {
                if let last = draft.points.last {
                    if hypot(clamped.x - last.x, clamped.y - last.y) >= 1.5 {
                        draft.points.append(clamped)
                    }
                } else {
                    draft.points.append(clamped)
                }
            }
            draft.end = clamped
            draftAnnotation = draft
            needsDisplay = true

        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch interaction {
        case .creatingSelection, .movingSelection, .resizingSelection:
            interaction = .none
            if selectionRect.width < 12 || selectionRect.height < 12 {
                selectionRect = .zero
            }
            studioState.hasSelection = selectionRect.width >= 12 && selectionRect.height >= 12
            onSelectionChanged?(selectionRect, false)
            updateCursor(at: convert(event.locationInWindow, from: nil))
            needsDisplay = true

        case .drawingAnnotation:
            interaction = .none
            if let draft = draftAnnotation {
                draftAnnotation = nil
                let isValid: Bool
                if draft.tool.usesDragPoints {
                    isValid = draft.points.count >= 2
                } else {
                    isValid = hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 4
                }
                if isValid {
                    studioState.commitAnnotation(draft)
                }
                needsDisplay = true
            }

        case .none:
            break
        }
    }

    // MARK: - Inline Text Editor

    private func beginInlineTextEditor(at point: CGPoint) {
        let clampedX = min(max(selectionRect.minX + 4, point.x), max(selectionRect.minX + 4, selectionRect.maxX - 130))
        let clampedY = min(max(selectionRect.minY + 4, point.y - 12), max(selectionRect.minY + 4, selectionRect.maxY - 30))
        let font = NSFont.systemFont(ofSize: studioState.currentFontSize, weight: .semibold)
        let fieldHeight = ceil(font.ascender - font.descender) + 10
        let maxW = max(120, selectionRect.maxX - clampedX - 6)
        let field = NSTextField(frame: NSRect(x: clampedX, y: clampedY, width: min(260, maxW), height: fieldHeight))
        field.isBordered = true
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.18)
        field.focusRingType = .none
        field.font = font
        field.textColor = studioState.currentNSColor
        field.placeholderAttributedString = NSAttributedString(
            string: "输入文字…",
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.65), .font: font]
        )
        field.delegate = self
        addSubview(field)
        activeTextField = field
        activeTextOrigin = CGPoint(x: clampedX + 2, y: clampedY + 4)
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextEditorIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            activeTextField?.removeFromSuperview()
            activeTextField = nil
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    // MARK: - Helpers

    private func updateCursor(at pt: CGPoint) {
        if let toolbarView, !toolbarView.isHidden, toolbarView.frame.contains(pt) {
            NSCursor.arrow.set()
            return
        }
        guard selectionRect.width >= 2, selectionRect.height >= 2 else {
            NSCursor.crosshair.set()
            return
        }
        if let handle = hitTestHandle(at: pt) {
            handle.cursor.set()
            return
        }
        if selectionRect.contains(pt) {
            if let tool = studioState.activeTool {
                tool.cursor.set()
            } else {
                NSCursor.openHand.set()
            }
            return
        }
        NSCursor.crosshair.set()
    }

    private func hitTestHandle(at pt: CGPoint) -> ResizeHandle? {
        for handle in ResizeHandle.allCases {
            let hp = handle.point(in: selectionRect)
            if hypot(pt.x - hp.x, pt.y - hp.y) <= 10 {
                return handle
            }
        }
        return nil
    }

    private func oppositePoint(for handle: ResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft:     return CGPoint(x: rect.maxX, y: rect.minY)
        case .top:         return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight:    return CGPoint(x: rect.minX, y: rect.minY)
        case .right:       return CGPoint(x: rect.minX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft:  return CGPoint(x: rect.maxX, y: rect.maxY)
        case .left:        return CGPoint(x: rect.maxX, y: rect.midY)
        }
    }

    private func shiftAnnotations(dx: CGFloat, dy: CGFloat) {
        guard dx != 0 || dy != 0 else { return }
        for idx in studioState.annotations.indices {
            studioState.annotations[idx].start.x += dx
            studioState.annotations[idx].start.y += dy
            studioState.annotations[idx].end.x += dx
            studioState.annotations[idx].end.y += dy
            for pIdx in studioState.annotations[idx].points.indices {
                studioState.annotations[idx].points[pIdx].x += dx
                studioState.annotations[idx].points[pIdx].y += dy
            }
        }
    }

    private func invalidateBaseCache() {
        cachedSelectionBase = nil
        cachedSelectionRectForBase = .zero
        cachedFilteredImages.removeAll()
    }

    private func ensureBaseImageCache() {
        guard selectionRect.width >= 2, selectionRect.height >= 2 else { return }
        if cachedSelectionBase == nil || cachedSelectionRectForBase != selectionRect {
            cachedSelectionBase = ScreenshotRenderer.compositeBaseImage(
                backdrops: backdrops,
                overlayOrigin: overlayOrigin,
                selectionRect: selectionRect,
                scale: backdropScale
            )
            cachedSelectionRectForBase = selectionRect
            cachedFilteredImages.removeAll()
        }
    }

    private func clampToBounds(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(bounds.minX, pt.x), bounds.maxX),
            y: min(max(bounds.minY, pt.y), bounds.maxY)
        )
    }

    private func clampPoint(_ pt: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(rect.minX, pt.x), rect.maxX),
            y: min(max(rect.minY, pt.y), rect.maxY)
        )
    }
}
