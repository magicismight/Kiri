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
    private let reset = NSButton()
    private let allow = NSSwitch()
    private let agents = NSTextField(labelWithString: "Allow Agent Screenshots")
    private let keyboard = NSButton()
    private let shottr = NSButton()
    private var retryOnReturn = false
    private var conflict: Shortcut?
    private static let keyboardURL = URL(
        string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!
    private static let shottrURL = URL(string: "shottr://settings")!

    private var hasShottr: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: Self.shottrURL) else { return false }
        return Bundle(url: app)?.bundleIdentifier == "cc.ffitch.shottr"
    }
    private var recording = false
    override var canBecomeKey: Bool { true }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 173), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Kiri"
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let capture = NSButton(title: "Capture", target: self, action: #selector(shoot))
        let open = NSButton(title: "Open Image…", target: App.shared, action: #selector(App.openImage))
        for (x, button, icon) in [(20, capture, "camera"), (206, open, "photo")] {
            button.controlSize = .large
            button.bezelStyle = .rounded
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.frame = NSRect(x: x - 4, y: 117, width: 182, height: 40)
        }
        capture.keyEquivalent = "\r"
        capture.setAccessibilityIdentifier("kiri.capture.now")
        open.keyEquivalent = "o"
        open.keyEquivalentModifierMask = .command
        open.setAccessibilityIdentifier("kiri.open")
        let separator = NSBox(frame: NSRect(x: 20, y: 100, width: 360, height: 1))
        separator.boxType = .separator
        let label = NSTextField(labelWithString: "Shortcut")
        label.frame = NSRect(x: 20, y: 59, width: 180, height: 20)
        record.frame = NSRect(x: 208, y: 52, width: 148, height: 34)
        record.target = self
        record.action = #selector(begin)
        record.setAccessibilityIdentifier("kiri.shortcut.record")
        record.toolTip = "Record New Shortcut"
        reset.frame = NSRect(x: 356, y: 57, width: 24, height: 24)
        reset.target = self
        reset.action = #selector(resetKey)
        reset.image = NSImage(
            systemSymbolName: "arrow.counterclockwise", accessibilityDescription: "Reset Shortcut")
        reset.imagePosition = .imageOnly
        reset.isBordered = false
        reset.toolTip = "Reset Shortcut"
        reset.setAccessibilityIdentifier("kiri.shortcut.reset")
        allow.target = self
        allow.action = #selector(changeAccess)
        allow.setAccessibilityIdentifier("kiri.agent.capture")
        allow.setAccessibilityLabel(agents.stringValue)
        allow.toolTip = "Let local tools list windows and take screenshots with Kiri."
        allow.controlSize = .small
        allow.sizeToFit()
        allow.setFrameOrigin(NSPoint(x: 380 - allow.frame.width, y: round(32 - allow.frame.height / 2)))
        agents.frame = NSRect(x: 20, y: 22, width: 290, height: 20)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.frame = NSRect(x: 20, y: 86, width: 360, height: 20)
        var x: CGFloat = 18
        for (button, title, name) in [
            (keyboard, "Keyboard Shortcuts…", "keyboard"), (shottr, "Shottr Settings…", "shottr"),
        ] {
            button.target = self
            button.action = #selector(openShortcutSettings(_:))
            button.isBordered = false
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.linkColor,
                ])
            button.setAccessibilityLabel(title)
            button.setAccessibilityIdentifier("kiri.shortcut.\(name)")
            let width = ceil(button.attributedTitle.size().width) + 6
            button.frame = NSRect(x: x, y: 56, width: width, height: 24)
            x += width + 10
        }
        shottr.toolTip = "Shottr → Hotkeys → Area"
        retry.frame = NSRect(x: 308, y: 53, width: 76, height: 30)
        retry.title = "Retry"
        retry.target = self
        retry.action = #selector(tryAgain)
        retry.setAccessibilityIdentifier("kiri.shortcut.retry")
        for item in [capture, open, separator, label, record, reset] {
            item.autoresizingMask = .minYMargin
            contentView?.addSubview(item)
        }
        for item in [detail, keyboard, shottr, retry, agents, allow] { contentView?.addSubview(item) }
        update(conflict: nil)
    }

    @objc private func changeAccess(_ sender: NSSwitch) {
        AgentCLI.enabled = sender.state == .on
    }

    func present() {
        update(conflict: App.shared.hotkey == nil ? (conflict ?? App.shared.shortcut) : nil)
        if !isVisible { center() }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func update(conflict: Shortcut?) {
        self.conflict = conflict
        recording = false
        record.title = App.shared.shortcut.name
        record.setAccessibilityLabel("Capture shortcut, \(record.title)")
        reset.isEnabled = App.shared.shortcut != .standard
        allow.state = AgentCLI.enabled ? .on : .off
        if let conflict {
            detail.stringValue =
                "\(conflict.name) is in use. Change it above or clear it in settings."
        }
        setGuidance(visible: conflict != nil, canRetry: conflict != nil)
    }

    private func setGuidance(visible: Bool, canRetry: Bool) {
        detail.isHidden = !visible
        retry.isHidden = !canRetry
        keyboard.isHidden = !canRetry
        shottr.isHidden = !canRetry || !hasShottr
        detail.frame =
            canRetry
            ? NSRect(x: 20, y: 86, width: 360, height: 20)
            : NSRect(x: 20, y: 57, width: 360, height: 34)
        let height: CGFloat = canRetry ? 233 : (visible ? 217 : 173)
        if contentView?.bounds.height != height { setContentSize(NSSize(width: 400, height: height)) }
    }

    @objc private func openShortcutSettings(_ sender: NSButton) {
        guard sender === keyboard || hasShottr else { return }
        retryOnReturn = NSWorkspace.shared.open(sender === keyboard ? Self.keyboardURL : Self.shottrURL)
    }

    func retryIfNeeded() {
        guard retryOnReturn else { return }
        retryOnReturn = false
        if isVisible, !recording, let conflict { apply(conflict) }
    }

    @objc func begin() {
        recording = true
        record.title = "Type shortcut"
        detail.stringValue = "Use ⌃, ⌥, or ⌘ with a letter or number. Press Esc to cancel."
        setGuidance(visible: true, canRetry: false)
    }

    override func sendEvent(_ event: NSEvent) {
        if recording, event.type == .keyDown {
            if event.keyCode == 53 {
                update(conflict: conflict)
            } else if let key = Shortcut.from(event) {
                apply(key)
            }
            return
        }
        super.sendEvent(event)
    }

    private func apply(_ key: Shortcut) { update(conflict: App.shared.register(key) ? nil : key) }
    @objc func tryAgain() { apply(conflict ?? App.shared.shortcut) }
    @objc func resetKey() { apply(.standard) }
    @objc func shoot() { App.shared.start() }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}
