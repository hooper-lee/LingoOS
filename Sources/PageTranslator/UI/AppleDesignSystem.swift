import AppKit
import SwiftUI

/// Centralized macOS HIG design tokens and native interaction primitives.
enum LingoTheme {
    static let accent = Color.accentColor
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let cardSurface = Color(nsColor: .controlBackgroundColor)
    static let textSurface = Color(nsColor: .textBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor)
    static let gradient = LinearGradient(
        colors: [Color.accentColor.opacity(0.88), Color.accentColor],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

struct LingoMark: View {
    var size: CGFloat = 44
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LingoTheme.gradient)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
            )
            .overlay(
                Image(systemName: "at")
                    .font(.system(size: size * 0.58, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
    }
}

/// Native macOS section header; keeps `eyebrow`/`title` in signature for call-site compatibility
/// while rendering only a compact subtitle since the window toolbar displays the pane title.
struct WorkspaceHeading: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    var body: some View {
        Text(subtitle)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func lingoCard(padding: CGFloat = 16, cornerRadius: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .background(
                LingoTheme.cardSurface,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(LingoTheme.hairline.opacity(0.55), lineWidth: 1)
            )
    }

    func floatingPanelShell(cornerRadius: CGFloat = 14) -> some View {
        modifier(FloatingPanelShell(cornerRadius: cornerRadius))
    }
}

/// Unified translucent HUD shell for floating NSPanels (toolbar, cards, capsule, OCR).
struct FloatingPanelShell: ViewModifier {
    var cornerRadius: CGFloat = 14
    @ObservedObject private var settings = AppSettings.shared

    func body(content: Content) -> some View {
        let opacity = max(0.5, min(1.0, settings.panelOpacity))
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThickMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.84))
                }
                .opacity(opacity)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.70), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: max(0, cornerRadius - 0.5), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                    .padding(0.5)
            )
    }
}

/// Interactive button style with native macOS hover and pressed feedback.
struct MacHoverButtonStyle: ButtonStyle {
    var selected: Bool = false
    var cornerRadius: CGFloat = 6
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        MacHoverButtonBody(
            configuration: configuration,
            selected: selected,
            cornerRadius: cornerRadius,
            tint: tint
        )
    }

    private struct MacHoverButtonBody: View {
        let configuration: Configuration
        let selected: Bool
        let cornerRadius: CGFloat
        let tint: Color
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(!isEnabled ? Color.secondary.opacity(0.6) : (selected ? tint : .primary))
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(backgroundColor)
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }

        private var backgroundColor: Color {
            if !isEnabled { return selected ? Color.primary.opacity(0.05) : .clear }
            if selected {
                return tint.opacity(configuration.isPressed ? 0.22 : (hovered ? 0.18 : 0.14))
            }
            if configuration.isPressed { return Color.primary.opacity(0.11) }
            if hovered { return Color.primary.opacity(0.07) }
            return .clear
        }
    }
}

/// Compact 26×26 icon button for floating panel headers (pin, speak, close).
struct MacIconButtonStyle: ButtonStyle {
    var active: Bool = false
    var size: CGFloat = 26
    var cornerRadius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        MacIconButtonBody(
            configuration: configuration,
            active: active,
            size: size,
            cornerRadius: cornerRadius
        )
    }

    private struct MacIconButtonBody: View {
        let configuration: Configuration
        let active: Bool
        let size: CGFloat
        let cornerRadius: CGFloat
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .frame(width: size, height: size)
                .foregroundStyle(active ? Color.accentColor : (hovered && isEnabled ? Color.primary : Color.secondary))
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(backgroundColor)
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
        }

        private var backgroundColor: Color {
            if !isEnabled { return .clear }
            if active {
                return Color.accentColor.opacity(configuration.isPressed ? 0.22 : (hovered ? 0.18 : 0.12))
            }
            if configuration.isPressed { return Color.primary.opacity(0.13) }
            if hovered { return Color.primary.opacity(0.08) }
            return .clear
        }
    }
}

/// Menu-row style used inside the status-bar popover (matches macOS Control Center rows).
struct MacMenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MacMenuRowBody(configuration: configuration)
    }

    private struct MacMenuRowBody: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(configuration.isPressed ? Color.primary.opacity(0.12) : (hovered ? Color.primary.opacity(0.075) : .clear))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.10), value: hovered)
        }
    }
}

/// Interactive card button style for workspace feature tiles.
struct MacInteractiveCardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        MacInteractiveCardBody(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct MacInteractiveCardBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(hovered ? Color.primary.opacity(0.025) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(hovered ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                )
                .scaleEffect(configuration.isPressed ? 0.99 : 1.0)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}

/// Compact keycap badge for keyboard shortcut hints.
struct KeycapBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
    }
}

/// Standard copy button with temporary 1.5s "已复制" visual confirmation.
struct CopyActionButton: View {
    enum Style {
        case bordered
        case borderless
        case hoverChip
    }

    var title: String = "复制"
    var copiedTitle: String = "已复制"
    var systemImage: String = "doc.on.doc"
    var style: Style = .bordered
    var font: Font = .body
    let textProvider: () -> String

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        switch style {
        case .bordered:
            Button(action: performCopy) { labelView }
                .buttonStyle(.bordered)
        case .borderless:
            Button(action: performCopy) { labelView }
                .buttonStyle(.borderless)
        case .hoverChip:
            Button(action: performCopy) {
                labelView
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }
            .buttonStyle(MacHoverButtonStyle(selected: copied, cornerRadius: 6, tint: .green))
        }
    }

    private var labelView: some View {
        Label {
            Text(copied ? copiedTitle : title)
        } icon: {
            Image(systemName: copied ? "checkmark" : systemImage)
                .foregroundStyle(copied ? Color.green : Color.secondary)
        }
        .font(font)
        .lineLimit(1)
        .fixedSize()
    }

    private func performCopy() {
        let text = textProvider()
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        resetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { copied = true }
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { copied = false }
        }
    }
}
