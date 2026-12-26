import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let name: String
    static let standard = Shortcut(code: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | cmdKey), name: "⌃⌘A")

    static func read() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "shortcut"),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return .standard }
        return value
    }

    @MainActor static func from(_ e: NSEvent) -> Self? {
        let f = e.modifierFlags
        guard !f.intersection([.control, .option, .command]).isEmpty,
            let key = e.characters(byApplyingModifiers: [])?.uppercased(),
            key.count == 1, key.range(of: "^[A-Z0-9]$", options: .regularExpression) != nil
        else { return nil }
        var mask: UInt32 = 0
        var label = ""
        let keys: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"),
            (.command, cmdKey, "⌘"),
        ]
        for (flag, value, glyph) in keys where f.contains(flag) {
            mask |= UInt32(value)
            label += glyph
        }
        return Shortcut(code: UInt32(e.keyCode), modifiers: mask, name: label + key)
    }
}

@MainActor final class ShortcutPanel: NSPanel {
    let record = NSButton()
    let detail = NSTextField(wrappingLabelWithString: "")
    let retry = NSButton()
    var recording = false
    override var canBecomeKey: Bool { true }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 344, height: 204), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Kiri"
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let label = NSTextField(labelWithString: "Capture Shortcut")
        label.frame = NSRect(x: 20, y: 156, width: 122, height: 20)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        record.frame = NSRect(x: 145, y: 148, width: 181, height: 36)
        record.bezelStyle = .rounded
        record.controlSize = .large
        record.target = self
        record.action = #selector(begin)
        record.setAccessibilityIdentifier("kiri.shortcut.record")
        retry.setAccessibilityIdentifier("kiri.shortcut.retry")
        record.toolTip = "Record New Shortcut"
        detail.frame = NSRect(x: 20, y: 87, width: 304, height: 49)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        let allow = NSButton(
            checkboxWithTitle: "Allow Agent Screenshots", target: self, action: #selector(changeAccess))
        allow.setAccessibilityIdentifier("kiri.agent.capture")
        allow.toolTip = "Let local tools use Kiri to list windows and take screenshots."
        allow.state = AgentCLI.enabled ? .on : .off
        allow.frame = NSRect(x: 18, y: 57, width: 304, height: 22)
        retry.frame = NSRect(x: 16, y: 15, width: 84, height: 30)
        retry.title = "Retry"
        retry.bezelStyle = .rounded
        retry.target = self
        retry.action = #selector(tryAgain)
        let reset = NSButton(title: "Reset", target: self, action: #selector(resetKey))
        reset.frame = NSRect(x: 112, y: 15, width: 94, height: 30)
        let capture = NSButton(title: "Capture Now", target: self, action: #selector(shoot))
        capture.frame = NSRect(x: 215, y: 15, width: 111, height: 30)
        reset.setAccessibilityIdentifier("kiri.shortcut.reset")
        capture.setAccessibilityIdentifier("kiri.capture.now")
        capture.keyEquivalent = "\r"
        for item in [label, record, detail, allow, retry, reset, capture] { contentView?.addSubview(item) }
    }

    @objc private func changeAccess(_ sender: NSButton) {
        AgentCLI.enabled = sender.state == .on
    }

    func present() {
        update(conflict: App.shared.hotkey == nil ? App.shared.shortcut : nil)
        center()
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func update(conflict: Shortcut? = nil) {
        recording = false
        record.title = App.shared.shortcut.name
        retry.isHidden = App.shared.hotkey != nil
        if let conflict {
            detail.stringValue =
                "\(conflict.name) is in use. Choose a new shortcut above or clear it in the other app.\nShottr → Settings → Hotkeys → Area → ×"
        } else {
            detail.stringValue = "Click the shortcut to change it."
        }
    }

    @objc func begin() {
        recording = true
        record.title = "Press a shortcut…"
        detail.stringValue = "Use ⌃, ⌥, or ⌘ with a letter or number. Press Esc to cancel."
    }

    override func sendEvent(_ event: NSEvent) {
        if recording, event.type == .keyDown {
            if event.keyCode == 53 {
                update(conflict: App.shared.hotkey == nil ? App.shared.shortcut : nil)
            } else if let key = Shortcut.from(event) {
                apply(key)
            } else {
                NSSound.beep()
            }
            return
        }
        super.sendEvent(event)
    }

    private func apply(_ key: Shortcut) { update(conflict: App.shared.register(key) ? nil : key) }
    @objc func tryAgain() { apply(App.shared.shortcut) }
    @objc func resetKey() { apply(.standard) }
    @objc func shoot() { App.shared.start() }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}
