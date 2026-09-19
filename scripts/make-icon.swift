// Generates the app's image assets with pure AppKit drawing (no design tooling):
//
//   1. Resources/AppIcon.iconset   -> iconutil -c icns -> Resources/AppIcon.icns
//   2. Resources/MenuBarIcon*.png  -> template (monochrome) menu-bar glyph
//
// Usage:
//   swiftc -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macos15.0 scripts/make-icon.swift -o /tmp/mkicon
//   /tmp/mkicon appicon  Resources/AppIcon.iconset
//   /tmp/mkicon menubar  Resources
//
// The menu-bar glyph is a *template* image: solid black with the 「文」 knocked out, so macOS
// tints it for light/dark mode and it carries the same visual weight as WeChat-style solid
// menu-bar icons (the previous SF Symbol book rendered too thin/small next to them).

import AppKit

let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "appicon"
let outArg = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "."

// MARK: - App icon ---------------------------------------------------------

let CANVAS: CGFloat = 1024
let INSET: CGFloat = 100
let RADIUS: CGFloat = 185

func squircle() -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: INSET, y: INSET, width: CANVAS - INSET * 2, height: CANVAS - INSET * 2),
                 xRadius: RADIUS, yRadius: RADIUS)
}

func drawCentered(_ text: String, font: NSFont, color: NSColor, center: NSPoint) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let size = text.size(withAttributes: attrs)
    text.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attrs)
}

func renderAppIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: CANVAS, height: CANVAS))
    image.lockFocus()
    defer { image.unlockFocus() }

    let rect = NSRect(x: 0, y: 0, width: CANVAS, height: CANVAS)
    squircle().addClip()

    let gradient = NSGradient(starting: NSColor(srgbRed: 0.231, green: 0.510, blue: 0.965, alpha: 1),
                             ending: NSColor(srgbRed: 0.486, green: 0.227, blue: 0.929, alpha: 1))!
    gradient.draw(in: rect, angle: -60)

    let highlight = NSGradient(starting: NSColor.white.withAlphaComponent(0.22),
                              ending: NSColor.white.withAlphaComponent(0.0))!
    highlight.draw(in: NSRect(x: 0, y: CANVAS * 0.45, width: CANVAS, height: CANVAS * 0.55), angle: -90)

    let shade = NSGradient(starting: NSColor.black.withAlphaComponent(0.16),
                          ending: NSColor.black.withAlphaComponent(0.0))!
    shade.draw(in: NSRect(x: 0, y: 0, width: CANVAS, height: CANVAS * 0.45), angle: 90)

    let shadow = NSShadow()
    shadow.shadowBlurRadius = 26
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    NSGraphicsContext.current?.saveGraphicsState()
    shadow.set()

    drawCentered("@", font: NSFont.systemFont(ofSize: 620, weight: .medium), color: .white,
                 center: NSPoint(x: CANVAS * 0.50, y: CANVAS * 0.50))

    NSGraphicsContext.current?.restoreGraphicsState()
    return image
}

func writeAppIconSet(to dir: String) {
    try? FileManager.default.removeItem(atPath: dir)
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    guard let tiff = renderAppIcon().tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { fatalError("app icon render failed") }

    let specs: [(String, Int)] = [
        ("icon_16x16", 16), ("icon_16x16@2x", 32),
        ("icon_32x32", 32), ("icon_32x32@2x", 64),
        ("icon_128x128", 128), ("icon_128x128@2x", 256),
        ("icon_256x256", 256), ("icon_256x256@2x", 512),
        ("icon_512x512", 512), ("icon_512x512@2x", 1024),
    ]
    for (name, px) in specs {
        guard let resized = rep.resized(to: NSSize(width: px, height: px)),
              let png = resized.representation(using: .png, properties: [:]) else { continue }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    print("wrote app iconset -> \(dir)")
}

// MARK: - Menu-bar template glyph ------------------------------------------

/// Solid rounded square with 「文」 knocked out. Template image: only the alpha channel matters.
///
/// Drawn into an explicit bitmap rep (NOT `lockFocus`) so the pixel size is exact — `lockFocus`
/// would silently double it on a Retina display.
func renderMenuBarGlyph(px: Int) -> NSImage {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: px, pixelsHigh: px,
                                     bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else {
        fatalError("menu bar glyph: cannot create bitmap")
    }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Solid mass, slightly inset so neighbouring icons keep breathing room.
    let inset = s * 0.045
    let radius = s * 0.27
    let body = NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2),
                            xRadius: radius, yRadius: radius)
    NSColor.black.setFill()
    body.fill()

    // Knock the glyph out so it reads as a hole in the mass.
    NSGraphicsContext.current?.compositingOperation = .destinationOut
    let font = NSFont(name: "PingFangSC-Semibold", size: s * 0.72)
        ?? NSFont.systemFont(ofSize: s * 0.72, weight: .semibold)
    drawCentered("@", font: font, color: .white,
                 center: NSPoint(x: s / 2, y: s / 2 - s * 0.02))

    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: NSSize(width: s, height: s))
    image.addRepresentation(rep)
    return image
}

func writeMenuBarIcons(to dir: String) {
    // 20pt logical: 1x = 20px, 2x = 40px (Retina menu bar), 3x kept for future-proofing.
    for (suffix, px) in [("MenuBarIcon.png", 20), ("MenuBarIcon@2x.png", 40), ("MenuBarIcon@3x.png", 60)] {
        let img = renderMenuBarGlyph(px: px)
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { continue }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(suffix))
    }
    print("wrote menu-bar template icons -> \(dir)")
}

// MARK: - Bitmap helper -----------------------------------------------------

extension NSBitmapImageRep {
    func resized(to size: NSSize) -> NSBitmapImageRep? {
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        out.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        self.draw(in: NSRect(origin: .zero, size: size),
                  from: NSRect(origin: .zero, size: self.size),
                  operation: .copy, fraction: 1.0, respectFlipped: false,
                  hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
        return out
    }
}

// MARK: - Entry --------------------------------------------------------------

switch mode {
case "menubar": writeMenuBarIcons(to: outArg)
default:        writeAppIconSet(to: outArg)
}
