import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let name: String
    static let standard = Shortcut(code: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | cmdKey), name: "⌃⌘A")

    private static let modifiersInOrder: [(NSEvent.ModifierFlags, Int, String, [String])] = [
        (.control, controlKey, "⌃", ["ctrl", "control"]),
        (.option, optionKey, "⌥", ["opt", "option", "alt"]),
        (.shift, shiftKey, "⇧", ["shift"]),
        (.command, cmdKey, "⌘", ["cmd", "command"]),
    ]
    private static let codes: [String: Int] = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E,
        "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J,
        "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O,
        "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
        "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y,
        "Z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8,
        "9": kVK_ANSI_9,
    ]

    static func parse(_ text: String) -> Self? {
        var parts = text.contains("+") ? text.components(separatedBy: "+") : text.map(String.init)
        guard let key = parts.popLast()?.uppercased(), let code = codes[key] else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts {
            guard let flag = modifiersInOrder.first(where: { $0.2 == part || $0.3.contains(part.lowercased()) })?.0,
                !flags.contains(flag)
            else { return nil }
            flags.insert(flag)
        }
        return make(key: key, code: UInt32(code), flags: flags)
    }

    @MainActor static func from(_ e: NSEvent) -> Self? {
        guard let key = e.characters(byApplyingModifiers: [])?.uppercased(), codes[key] != nil else { return nil }
        return make(key: key, code: UInt32(e.keyCode), flags: e.modifierFlags)
    }

    private static func make(key: String, code: UInt32, flags: NSEvent.ModifierFlags) -> Self? {
        guard !flags.intersection([.control, .option, .command]).isEmpty else { return nil }
        var mask: UInt32 = 0
        var label = ""
        for (flag, value, glyph, _) in modifiersInOrder where flags.contains(flag) {
            mask |= UInt32(value)
            label += glyph
        }
        return Shortcut(code: code, modifiers: mask, name: label + key)
    }
}

@MainActor final class ShortcutPanel: NSPanel {
    private struct PendingEdit {
        let key: Setting
        let edit: SettingEdit
        let revision: Int
    }

    private let configuration: Configuration
    private var shortcutState: SettingState
    private var accessState: SettingState
    private var retryEdit: PendingEdit?
    private static let normalHeight: CGFloat = 226
    let record = NSButton()
    let detail = NSTextField(wrappingLabelWithString: "")
    let retry = NSButton()
    private let shortcutOptions = NSPopUpButton(frame: .zero, pullsDown: true)
    private let accessOptions = NSPopUpButton(frame: .zero, pullsDown: true)
    private let allow = NSSwitch()
    private let agents = NSTextField(labelWithString: "Allow Agent Screenshots")
    private let permissionNote = NSTextField(labelWithString: "Requires screen access in macOS System Settings.")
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
    var isRecordingShortcut: Bool { isVisible && recording }
    override var canBecomeKey: Bool { true }

    init(configuration: Configuration = App.shared.configuration) {
        self.configuration = configuration
        shortcutState = configuration.state(.shortcut)
        accessState = configuration.state(.agentEnabled)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: Self.normalHeight), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Kiri"
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let statusIcon = NSImageView()
        statusIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        statusIcon.symbolConfiguration = .init(pointSize: 26, weight: .medium)
        statusIcon.contentTintColor = .systemGreen
        statusIcon.frame = NSRect(x: 18, y: 170, width: 36, height: 36)
        let status = NSTextField(labelWithString: "Kiri is installed and running")
        status.font = .systemFont(ofSize: 16, weight: .semibold)
        status.frame = NSRect(x: 62, y: 186, width: 318, height: 22)
        status.setAccessibilityIdentifier("kiri.status.running")
        let runningNote = NSTextField(labelWithString: "You can close this window anytime.")
        runningNote.font = .systemFont(ofSize: 13)
        runningNote.textColor = .secondaryLabelColor
        runningNote.frame = NSRect(x: 62, y: 165, width: 318, height: 18)
        runningNote.setAccessibilityIdentifier("kiri.status.close")
        let capture = NSButton(title: "Take Screenshot", target: self, action: #selector(shoot))
        capture.controlSize = .large
        capture.bezelStyle = .rounded
        capture.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        capture.imagePosition = .imageLeading
        capture.imageHugsTitle = true
        capture.frame = NSRect(x: 16, y: 117, width: 368, height: 40)
        capture.keyEquivalent = "\r"
        capture.setAccessibilityIdentifier("kiri.capture.now")
        let separator = NSBox(frame: NSRect(x: 20, y: 100, width: 360, height: 1))
        separator.boxType = .separator
        let label = NSTextField(labelWithString: "Capture Shortcut")
        label.frame = NSRect(x: 20, y: 59, width: 180, height: 20)
        record.frame = NSRect(x: 208, y: 52, width: 148, height: 34)
        record.target = self
        record.action = #selector(begin)
        record.setAccessibilityIdentifier("kiri.shortcut.record")
        record.toolTip = "Record New Shortcut"
        for (options, y, name, key) in [
            (shortcutOptions, 57, "Shortcut", Setting.shortcut),
            (accessOptions, 20, "Agent Screenshots", .agentEnabled),
        ] {
            options.frame = NSRect(x: 356, y: y, width: 24, height: 24)
            options.isBordered = false
            (options.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            options.imagePosition = .imageOnly
            options.setAccessibilityLabel("\(name) Options")
            options.setAccessibilityIdentifier("kiri.\(key.rawValue).options")
        }
        allow.target = self
        allow.action = #selector(changeAccess)
        allow.setAccessibilityIdentifier("kiri.agent.capture")
        allow.setAccessibilityLabel(agents.stringValue)
        allow.toolTip = "Let local tools list windows and take screenshots with Kiri’s existing macOS access."
        allow.controlSize = .small
        allow.sizeToFit()
        allow.setFrameOrigin(NSPoint(x: 348 - allow.frame.width, y: round(32 - allow.frame.height / 2)))
        agents.frame = NSRect(x: 20, y: 22, width: 275, height: 20)
        permissionNote.font = .systemFont(ofSize: 11)
        permissionNote.textColor = .secondaryLabelColor
        permissionNote.frame = NSRect(x: 20, y: 6, width: 285, height: 16)
        permissionNote.setAccessibilityIdentifier("kiri.permission.note")
        contentView?.addSubview(permissionNote)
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
        for item in [statusIcon, status, runningNote, capture, separator, label, record, shortcutOptions] {
            item.autoresizingMask = .minYMargin
            contentView?.addSubview(item)
        }
        for item in [detail, keyboard, shottr, retry, agents, allow, accessOptions] { contentView?.addSubview(item) }
        update(conflict: nil)
    }

    private func options(_ button: NSPopUpButton, for state: SettingState) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let icon = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        icon.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Options")
        let source = state.saved == nil ? "Default" : "Custom"
        button.toolTip = "\(source) · \(state.value.label)"
        func add(_ title: String, _ edit: SettingEdit, enabled: Bool) {
            let item = menu.addItem(withTitle: title, action: #selector(selectOption(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.representedObject = PendingEdit(key: state.key, edit: edit, revision: state.revision)
            item.setAccessibilityIdentifier("kiri.\(state.key.rawValue).\(edit.name)")
        }
        let previous = state.previous?.label ?? "Default · \(state.key.fallback.label)"
        add(state.canUndo ? "Undo Change (\(previous))" : "Undo Change", .undo, enabled: state.canUndo)
        add("Reset to Default (\(state.key.fallback.label))", .reset, enabled: state.saved != nil)
        button.menu = menu
    }

    @objc private func selectOption(_ sender: NSMenuItem) {
        if let pending = sender.representedObject as? PendingEdit { apply(pending) }
    }

    @objc private func changeAccess(_ sender: NSSwitch) {
        apply(
            PendingEdit(
                key: .agentEnabled, edit: .set(.agentEnabled(sender.state == .on)), revision: accessState.revision))
    }

    func refresh(_ key: Setting) {
        switch key {
        case .agentEnabled:
            accessState = configuration.state(key)
            let access = configuration.captureAccess
            allow.state = access.agentEnabled ? .on : .off
            permissionNote.isHidden = !access.agentEnabled || access.screenCapture
            options(accessOptions, for: accessState)
        case .shortcut:
            update(conflict: nil)
        }
    }

    func present() {
        update(conflict: App.shared.hotkey == nil ? (conflict ?? App.shared.shortcut) : nil)
        if !isVisible { center() }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func update(conflict: Shortcut?) {
        self.conflict = conflict
        if conflict == nil { retryEdit = nil }
        recording = false
        shortcutState = configuration.state(.shortcut)
        record.title = shortcutState.value.label
        record.setAccessibilityLabel("Capture shortcut, \(record.title)")
        options(shortcutOptions, for: shortcutState)
        refresh(.agentEnabled)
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
        let height = Self.normalHeight + (canRetry ? 60 : (visible ? 44 : 0))
        if contentView?.bounds.height != height { setContentSize(NSSize(width: 400, height: height)) }
    }

    @objc private func openShortcutSettings(_ sender: NSButton) {
        guard sender === keyboard || hasShottr else { return }
        retryOnReturn = NSWorkspace.shared.open(sender === keyboard ? Self.keyboardURL : Self.shottrURL)
    }

    func retryIfNeeded() {
        guard retryOnReturn else { return }
        retryOnReturn = false
        if isVisible, !recording, conflict != nil { tryAgain() }
    }

    @objc func begin() {
        recording = true
        record.title = "Type shortcut"
        detail.stringValue = "Use ⌃, ⌥, or ⌘ with a letter or number. Press Esc to cancel."
        setGuidance(visible: true, canRetry: false)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !recording, event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "o",
            event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
        {
            App.shared.openImage()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if recording, event.type == .keyDown {
            if event.keyCode == 53 {
                update(conflict: conflict)
            } else if let key = Shortcut.from(event) {
                apply(PendingEdit(key: .shortcut, edit: .set(.shortcut(key)), revision: shortcutState.revision))
            }
            return
        }
        super.sendEvent(event)
    }

    private func apply(_ pending: PendingEdit) {
        do {
            try configuration.apply(pending.edit, to: pending.key, revision: pending.revision, fromPanel: true)
            refresh(pending.key)
        } catch let error as AgentError where error.code == "shortcut_unavailable" {
            retryEdit = pending
            let desired = try? shortcutState.choice(after: pending.edit)
            if case .shortcut(let key) = desired ?? Setting.shortcut.fallback { update(conflict: key) }
        } catch {
            update(conflict: nil)
            detail.stringValue = "Settings changed. Check the current value and try again."
            setGuidance(visible: true, canRetry: false)
        }
    }

    @objc func tryAgain() {
        let current = shortcutState.saved.map(SettingEdit.set) ?? .reset
        apply(retryEdit ?? PendingEdit(key: .shortcut, edit: current, revision: shortcutState.revision))
    }
    @objc func shoot() { App.shared.start() }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}
