import AppKit
import CoreGraphics
import CoreImage
import ScreenCaptureKit
import Vision

// MARK: - Frozen Screen Backdrop

struct ScreenBackdrop: @unchecked Sendable {
    let frame: CGRect
    let scale: CGFloat
    let image: CGImage

    private struct ScreenInfo: Sendable {
        let frame: CGRect
        let scale: CGFloat
        let displayID: CGDirectDisplayID?
    }

    /// Captures all active displays at native backing resolution with ScreenCaptureKit,
    /// falling back to `/usr/sbin/screencapture` on the active display if needed.
    static func captureAllScreens() async -> [ScreenBackdrop] {
        let screens = await MainActor.run {
            NSScreen.screens.map { screen in
                let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                    .map { CGDirectDisplayID($0.uint32Value) }
                return ScreenInfo(frame: screen.frame, scale: max(1, screen.backingScaleFactor), displayID: displayID)
            }
        }
        if let scBackdrops = await captureWithScreenCaptureKit(screens: screens), !scBackdrops.isEmpty {
            return scBackdrops
        }
        return await captureFallbackWithCLI(screens: screens)
    }

    private static func captureWithScreenCaptureKit(screens: [ScreenInfo]) async -> [ScreenBackdrop]? {
        guard !screens.isEmpty else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let ourBundleID = Bundle.main.bundleIdentifier
            let excludedApps = content.applications.filter {
                ourBundleID != nil && $0.bundleIdentifier == ourBundleID
            }

            var result: [ScreenBackdrop] = []
            for screen in screens {
                guard let displayID = screen.displayID,
                      let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    continue
                }
                let filter = SCContentFilter(
                    display: display,
                    excludingApplications: excludedApps,
                    exceptingWindows: []
                )
                let scale = screen.scale
                let config = SCStreamConfiguration()
                config.width = max(1, Int((screen.frame.width * scale).rounded()))
                config.height = max(1, Int((screen.frame.height * scale).rounded()))
                config.showsCursor = false
                config.capturesAudio = false

                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                result.append(ScreenBackdrop(frame: screen.frame, scale: scale, image: image))
            }
            return result.isEmpty ? nil : result
        } catch {
            Log.warn("ScreenCaptureKit backdrop capture failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func captureFallbackWithCLI(screens: [ScreenInfo]) async -> [ScreenBackdrop] {
        guard let primaryMaxY = screens.first?.frame.maxY else { return [] }
        var result: [ScreenBackdrop] = []
        for screen in screens {
            let quartzRect = CGRect(
                x: screen.frame.minX,
                y: primaryMaxY - screen.frame.maxY,
                width: screen.frame.width,
                height: screen.frame.height
            )
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("lingo-backdrop-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: url) }

            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = [
                "-x", "-o", "-R",
                "\(Int(quartzRect.minX.rounded())),\(Int(quartzRect.minY.rounded())),\(Int(quartzRect.width.rounded())),\(Int(quartzRect.height.rounded()))",
                url.path,
            ]
            do {
                try task.run()
                task.waitUntilExit()
                if task.terminationStatus == 0, let image = OCRCapture.loadCGImage(at: url) {
                    result.append(ScreenBackdrop(frame: screen.frame, scale: screen.scale, image: image))
                }
            } catch {
                Log.warn("Fallback backdrop capture failed: \(error.localizedDescription)")
            }
        }
        return result
    }
}

// MARK: - Annotation Models & State

enum ScreenshotTool: String, CaseIterable, Identifiable, Equatable {
    case rectangle
    case ellipse
    case line
    case arrow
    case pen
    case text
    case highlighter
    case mosaic
    case blur
    case stepNumber

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rectangle: return "矩形框"
        case .ellipse: return "椭圆框"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .text: return "文字"
        case .highlighter: return "荧光笔"
        case .mosaic: return "马赛克"
        case .blur: return "高斯模糊"
        case .stepNumber: return "序号标记"
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .text: return "textformat"
        case .highlighter: return "highlighter"
        case .mosaic: return "square.grid.3x3.fill"
        case .blur: return "aqi.medium"
        case .stepNumber: return "1.circle"
        }
    }

    var usesPrivacyIntensity: Bool {
        self == .mosaic || self == .blur
    }

    var usesDragPoints: Bool {
        self == .pen || self == .highlighter
    }

    var cursor: NSCursor {
        self == .text ? .iBeam : .crosshair
    }
}

enum ScreenshotStrokeSize: Int, CaseIterable, Identifiable {
    case small = 0
    case medium = 1
    case large = 2

    var id: Int { rawValue }

    var lineWidth: CGFloat {
        switch self {
        case .small: return 2.0
        case .medium: return 3.5
        case .large: return 6.0
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .small: return 14
        case .medium: return 18
        case .large: return 24
        }
    }

    var mosaicScale: CGFloat {
        switch self {
        case .small: return 9
        case .medium: return 15
        case .large: return 24
        }
    }

    var blurRadius: CGFloat {
        switch self {
        case .small: return 7
        case .medium: return 14
        case .large: return 22
        }
    }

    var dotDiameter: CGFloat {
        switch self {
        case .small: return 6
        case .medium: return 10
        case .large: return 14
        }
    }

    var label: String {
        switch self {
        case .small: return "细"
        case .medium: return "中"
        case .large: return "粗"
        }
    }
}

struct ScreenshotColor: Equatable {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    static let palette: [ScreenshotColor] = [
        ScreenshotColor(red: 1.00, green: 0.23, blue: 0.19), // Red
        ScreenshotColor(red: 1.00, green: 0.58, blue: 0.00), // Orange
        ScreenshotColor(red: 1.00, green: 0.80, blue: 0.00), // Yellow
        ScreenshotColor(red: 0.20, green: 0.78, blue: 0.35), // Green
        ScreenshotColor(red: 0.00, green: 0.48, blue: 1.00), // Blue
        ScreenshotColor(red: 0.69, green: 0.32, blue: 0.87), // Purple
        ScreenshotColor(red: 1.00, green: 1.00, blue: 1.00), // White
        ScreenshotColor(red: 0.11, green: 0.11, blue: 0.12), // Ink Black
    ]
}

struct ScreenshotAnnotation: Identifiable, Equatable {
    let id: UUID
    let tool: ScreenshotTool
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint]
    var color: ScreenshotColor
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var intensity: CGFloat
    var text: String
    var stepNumber: Int

    init(
        id: UUID = UUID(),
        tool: ScreenshotTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint] = [],
        color: ScreenshotColor = ScreenshotColor.palette[0],
        lineWidth: CGFloat = 3.5,
        fontSize: CGFloat = 18,
        intensity: CGFloat = 15,
        text: String = "",
        stepNumber: Int = 1
    ) {
        self.id = id
        self.tool = tool
        self.start = start
        self.end = end
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.intensity = intensity
        self.text = text
        self.stepNumber = stepNumber
    }

    var normalizedRect: CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }
}

@MainActor
final class ScreenshotStudioState: ObservableObject {
    @Published var activeTool: ScreenshotTool? = nil
    @Published var selectedColorIndex: Int = 0
    @Published var strokeSize: ScreenshotStrokeSize = .medium
    @Published var annotations: [ScreenshotAnnotation] = []
    @Published var redoStack: [ScreenshotAnnotation] = []
    @Published var toastMessage: String? = nil
    @Published var hasSelection: Bool = false

    private var toastTask: Task<Void, Never>?

    var canUndo: Bool { !annotations.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var nextStepNumber: Int {
        (annotations.filter { $0.tool == .stepNumber }.map(\.stepNumber).max() ?? 0) + 1
    }

    var currentColor: ScreenshotColor {
        let idx = max(0, min(selectedColorIndex, ScreenshotColor.palette.count - 1))
        return ScreenshotColor.palette[idx]
    }

    var currentNSColor: NSColor { currentColor.nsColor }
    var currentLineWidth: CGFloat { strokeSize.lineWidth }
    var currentFontSize: CGFloat { strokeSize.fontSize }
    var currentIntensity: CGFloat {
        activeTool == .blur ? strokeSize.blurRadius : strokeSize.mosaicScale
    }

    func toggleTool(_ tool: ScreenshotTool) {
        activeTool = activeTool == tool ? nil : tool
    }

    func commitAnnotation(_ annotation: ScreenshotAnnotation) {
        annotations.append(annotation)
        redoStack.removeAll()
    }

    func undo() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        annotations.append(next)
    }

    func resetForNewSession() {
        activeTool = nil
        annotations.removeAll()
        redoStack.removeAll()
        toastMessage = nil
        hasSelection = false
        toastTask?.cancel()
        toastTask = nil
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard let self, !Task.isCancelled else { return }
            self.toastMessage = nil
        }
    }
}

// MARK: - CoreGraphics & CoreImage Renderer

enum ScreenshotRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private struct FilterCacheKey: Hashable {
        let tool: ScreenshotTool
        let intensity: Int
    }

    static func compositeBaseImage(
        backdrops: [ScreenBackdrop],
        overlayOrigin: CGPoint,
        selectionRect: CGRect,
        scale: CGFloat
    ) -> CGImage? {
        let pxW = max(1, Int((selectionRect.width * scale).rounded()))
        let pxH = max(1, Int((selectionRect.height * scale).rounded()))
        guard let ctx = makeContext(width: pxW, height: pxH) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -selectionRect.minX, y: -selectionRect.minY)
        ctx.interpolationQuality = .high
        for backdrop in backdrops {
            let localFrame = backdrop.frame.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
            ctx.draw(backdrop.image, in: localFrame)
        }
        return ctx.makeImage()
    }

    static func filteredImage(
        from base: CGImage,
        kind: ScreenshotTool,
        intensity: CGFloat,
        scale: CGFloat
    ) -> CGImage? {
        let ciInput = CIImage(cgImage: base)
        let extent = ciInput.extent
        let clamped = ciInput.clampedToExtent()
        let output: CIImage?
        switch kind {
        case .mosaic:
            guard let filter = CIFilter(name: "CIPixellate") else { return nil }
            filter.setValue(clamped, forKey: kCIInputImageKey)
            filter.setValue(max(2, intensity * scale), forKey: kCIInputScaleKey)
            output = filter.outputImage?.cropped(to: extent)
        case .blur:
            guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
            filter.setValue(clamped, forKey: kCIInputImageKey)
            filter.setValue(max(2, intensity * scale), forKey: kCIInputRadiusKey)
            output = filter.outputImage?.cropped(to: extent)
        default:
            return nil
        }
        guard let output else { return nil }
        return ciContext.createCGImage(output, from: extent)
    }

    static func renderFinalImage(
        backdrops: [ScreenBackdrop],
        overlayOrigin: CGPoint,
        selectionRect: CGRect,
        annotations: [ScreenshotAnnotation],
        scale: CGFloat
    ) -> CGImage? {
        guard let base = compositeBaseImage(
            backdrops: backdrops,
            overlayOrigin: overlayOrigin,
            selectionRect: selectionRect,
            scale: scale
        ) else { return nil }
        guard !annotations.isEmpty else { return base }

        let pxW = base.width
        let pxH = base.height
        guard let ctx = makeContext(width: pxW, height: pxH) else { return base }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -selectionRect.minX, y: -selectionRect.minY)
        drawAnnotations(annotations, in: ctx, selectionRect: selectionRect, baseImage: base, scale: scale)
        return ctx.makeImage()
    }

    static func drawAnnotations(
        _ annotations: [ScreenshotAnnotation],
        in ctx: CGContext,
        selectionRect: CGRect,
        baseImage: CGImage?,
        scale: CGFloat,
        filteredCache: [String: CGImage] = [:]
    ) {
        guard !annotations.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: selectionRect)

        var localFilterCache = filteredCache
        // 1. Privacy effects (mosaic & blur) first so markup can sit cleanly on top.
        for ann in annotations where ann.tool.usesPrivacyIntensity {
            let rect = ann.normalizedRect
            guard rect.width >= 2, rect.height >= 2, let baseImage else { continue }
            let key = "\(ann.tool.rawValue)-\(Int(ann.intensity.rounded()))"
            let filtered: CGImage?
            if let cached = localFilterCache[key] {
                filtered = cached
            } else {
                filtered = filteredImage(from: baseImage, kind: ann.tool, intensity: ann.intensity, scale: scale)
                if let filtered { localFilterCache[key] = filtered }
            }
            if let filtered {
                ctx.saveGState()
                ctx.clip(to: rect)
                ctx.draw(filtered, in: selectionRect)
                ctx.restoreGState()
            }
        }

        // 2. Vector shapes, strokes, numbers, and text.
        for ann in annotations where !ann.tool.usesPrivacyIntensity {
            drawVectorAnnotation(ann, in: ctx)
        }
        ctx.restoreGState()
    }

    private static func drawVectorAnnotation(_ ann: ScreenshotAnnotation, in ctx: CGContext) {
        let color = ann.color.nsColor
        switch ann.tool {
        case .rectangle:
            let rect = ann.normalizedRect
            guard rect.width >= 2, rect.height >= 2 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(ann.lineWidth)
            ctx.setLineJoin(.round)
            ctx.stroke(rect)
            ctx.restoreGState()

        case .ellipse:
            let rect = ann.normalizedRect
            guard rect.width >= 2, rect.height >= 2 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(ann.lineWidth)
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()

        case .line:
            let dist = hypot(ann.end.x - ann.start.x, ann.end.y - ann.start.y)
            guard dist >= 2 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(ann.lineWidth)
            ctx.setLineCap(.round)
            ctx.move(to: ann.start)
            ctx.addLine(to: ann.end)
            ctx.strokePath()
            ctx.restoreGState()

        case .arrow:
            drawArrow(from: ann.start, to: ann.end, color: color, lineWidth: ann.lineWidth, in: ctx)

        case .pen:
            drawSmoothStroke(points: ann.points, color: color, lineWidth: ann.lineWidth, in: ctx)

        case .highlighter:
            drawSmoothStroke(
                points: ann.points,
                color: color.withAlphaComponent(0.36),
                lineWidth: max(12, ann.lineWidth * 4.5),
                in: ctx
            )

        case .stepNumber:
            let radius = max(11, ann.fontSize * 0.68)
            let center = ann.start
            let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            ctx.saveGState()
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: circleRect)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: circleRect)

            let label = "\(ann.stepNumber)" as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize: radius * 1.1, weight: .bold)
            let textColor: NSColor = (ann.color.red > 0.85 && ann.color.green > 0.85 && ann.color.blue > 0.85)
                ? .black
                : .white
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
            let size = label.size(withAttributes: attrs)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            label.draw(
                at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2),
                withAttributes: attrs
            )
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()

        case .text:
            let trimmed = ann.text.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { return }
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 2
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: ann.fontSize, weight: .semibold),
                .foregroundColor: color,
                .shadow: shadow,
            ]
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            (trimmed as NSString).draw(at: ann.start, withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()

        case .mosaic, .blur:
            break
        }
    }

    private static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat,
        in ctx: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 4 else { return }

        let headLength = min(length * 0.55, max(13, lineWidth * 4.2))
        let headHalfWidth = headLength * 0.44
        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux

        let baseCenter = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
        let shaftEnd = CGPoint(x: end.x - ux * (headLength * 0.72), y: end.y - uy * (headLength * 0.72))
        let leftWing = CGPoint(x: baseCenter.x + px * headHalfWidth, y: baseCenter.y + py * headHalfWidth)
        let rightWing = CGPoint(x: baseCenter.x - px * headHalfWidth, y: baseCenter.y - py * headHalfWidth)

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        ctx.move(to: end)
        ctx.addLine(to: leftWing)
        ctx.addLine(to: rightWing)
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawSmoothStroke(
        points: [CGPoint],
        color: NSColor,
        lineWidth: CGFloat,
        in ctx: CGContext
    ) {
        guard !points.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            ctx.move(to: points[0])
            ctx.addLine(to: points[0])
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        ctx.move(to: points[0])
        if points.count == 2 {
            ctx.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[i].x + points[i + 1].x) / 2,
                    y: (points[i].y + points[i + 1].y) / 2
                )
                ctx.addQuadCurve(to: mid, control: points[i])
            }
            ctx.addLine(to: points[points.count - 1])
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: max(1, width),
            height: max(1, height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    static func pngData(from cgImage: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }

    @MainActor
    static func copyToPasteboard(_ cgImage: CGImage) {
        let board = NSPasteboard.general
        board.clearContents()
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let image = NSImage(size: NSSize(width: cgImage.width, height: cgImage.height))
        image.addRepresentation(rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            board.declareTypes([.png, .tiff], owner: nil)
            board.setData(png, forType: .png)
            if let tiff = image.tiffRepresentation {
                board.setData(tiff, forType: .tiff)
            }
        } else {
            board.writeObjects([image])
        }
    }

    static func toolbarFrame(
        selectionRect: CGRect,
        toolbarSize: NSSize,
        visible: CGRect
    ) -> CGRect {
        let margin: CGFloat = 12
        let gap: CGFloat = 10
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - toolbarSize.width - margin)
        let x = min(max(selectionRect.midX - toolbarSize.width / 2, minX), maxX)

        // AppKit origin is bottom-left: try below selection first, then above, then inside bottom.
        let belowY = selectionRect.minY - toolbarSize.height - gap
        let aboveY = selectionRect.maxY + gap
        let y: CGFloat
        if belowY >= visible.minY + margin {
            y = belowY
        } else if aboveY + toolbarSize.height <= visible.maxY - margin {
            y = aboveY
        } else {
            let insideY = selectionRect.minY + margin
            y = min(max(insideY, visible.minY + margin), max(visible.minY + margin, visible.maxY - toolbarSize.height - margin))
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: toolbarSize)
    }
}

// MARK: - QR & Barcode Scanner

enum ScreenshotQRScanner {
    static func scan(_ cgImage: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNDetectBarcodesRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    var seen = Set<String>()
                    var payloads: [String] = []
                    for obs in request.results ?? [] {
                        guard let value = obs.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !value.isEmpty,
                              seen.insert(value).inserted else { continue }
                        payloads.append(value)
                    }
                    continuation.resume(returning: payloads)
                } catch {
                    Log.warn("QR/Barcode scan failed: \(error.localizedDescription)")
                    continuation.resume(returning: [])
                }
            }
        }
    }
}
