import SwiftUI
import Carbon.HIToolbox

/// Captures a key combination. Wraps an `NSView` so we get the real virtual keycode,
/// which is what Carbon's `RegisterEventHotKey` needs.
struct HotkeyField: NSViewRepresentable {

    @Binding var spec: HotkeySpec
    var onCommit: () -> Void

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.onKey = { keyCode, flags in
            guard let captured = HotkeySpec(keyCode: keyCode, nsFlags: flags) else { return }
            spec = captured
            onCommit()
        }
        view.displayString = spec.displayString
        return view
    }

    func updateNSView(_ view: RecorderView, context: Context) {
        view.displayString = spec.displayString
        view.onKey = { keyCode, flags in
            guard let captured = HotkeySpec(keyCode: keyCode, nsFlags: flags) else { return }
            spec = captured
            onCommit()
        }
    }

    final class RecorderView: NSView {
        var onKey: ((UInt16, NSEvent.ModifierFlags) -> Void)?
        var displayString: String = "" { didSet { refresh() } }

        private let label = NSTextField(labelWithString: "")
        private var tracking = false

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.cornerRadius = 6
            layer?.borderWidth = 1

            label.alignment = .center
            label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            refresh()
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var intrinsicContentSize: NSSize { NSSize(width: 110, height: 24) }
        override var acceptsFirstResponder: Bool { true }

        override func becomeFirstResponder() -> Bool {
            tracking = true
            // Pause active Carbon hotkeys while recording so an existing shortcut can be re-assigned.
            HotkeyCenter.shared.unregisterAll()
            refresh()
            return super.becomeFirstResponder()
        }

        override func resignFirstResponder() -> Bool {
            tracking = false
            AppDelegate.shared?.installHotkeys()
            refresh()
            return super.resignFirstResponder()
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
        }

        override func keyDown(with event: NSEvent) {
            // Esc cancels recording.
            if event.keyCode == UInt16(kVK_Escape) {
                window?.makeFirstResponder(nil)
                return
            }
            let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
            guard !flags.isEmpty else {
                NSSound.beep()
                return
            }
            onKey?(event.keyCode, flags)
            refresh()
            window?.makeFirstResponder(nil)
        }

        private func refresh() {
            label.stringValue = tracking ? "按下快捷键…" : displayString
            let accent = NSColor.controlAccentColor
            layer?.borderColor = (tracking ? accent : NSColor.separatorColor).cgColor
            layer?.backgroundColor = (tracking ? accent.withAlphaComponent(0.12) : .clear).cgColor
        }
    }
}
