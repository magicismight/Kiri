import AppKit

private extension SettingValue {
    @MainActor var label: String {
        switch self {
        case .shortcut(let key): L10n.leftToRight(key.name)
        case .agentEnabled(let enabled): enabled ? L("On") : L("Off")
        }
    }
}

@MainActor final class SettingsPanel: NSPanel {
    private struct PendingEdit {
        let key: Setting
        let edit: SettingEdit
        let revision: Int
    }

    private let configuration: Configuration
    private var shortcutState: SettingState
    private var accessState: SettingState
    private var retryEdit: PendingEdit?
    let record = NSButton()
    let detail = NSTextField(wrappingLabelWithString: "")
    let retry = NSButton()
    private let shortcutOptions = NSPopUpButton(frame: .zero, pullsDown: true)
    private let accessOptions = NSPopUpButton(frame: .zero, pullsDown: true)
    private let allow = NSSwitch()
    private let agents = NSTextField(labelWithString: "")
    private let permissionNote = NSTextField(wrappingLabelWithString: "")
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

    private let defaults: UserDefaults
    private let statusIcon = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private let runningNote = NSTextField(labelWithString: "")
    private let capture = NSButton()
    private let separator = NSBox()
    private let shortcutLabel = NSTextField(labelWithString: "")
    private let languageLabel = NSTextField(labelWithString: "")
    let language = NSPopUpButton(frame: .zero, pullsDown: false)
    let updates: UpdateRow

    init(
        configuration: Configuration = App.shared.configuration, defaults: UserDefaults = .standard,
        updates: UpdateRow = UpdateRow()
    ) {
        self.configuration = configuration
        self.defaults = defaults
        self.updates = updates
        shortcutState = configuration.state(.shortcut)
        accessState = configuration.state(.agentEnabled)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 432, height: 280), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Kiri"
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        statusIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        statusIcon.symbolConfiguration = .init(pointSize: 26, weight: .medium)
        statusIcon.contentTintColor = .systemGreen
        status.font = .systemFont(ofSize: 16, weight: .semibold)
        status.setAccessibilityIdentifier("kiri.status.running")
        runningNote.font = .systemFont(ofSize: 13)
        runningNote.textColor = .secondaryLabelColor
        runningNote.setAccessibilityIdentifier("kiri.status.close")
        capture.target = self
        capture.action = #selector(shoot)
        capture.controlSize = .large
        capture.bezelStyle = .rounded
        capture.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        capture.imageHugsTitle = true
        capture.keyEquivalent = "\r"
        capture.setAccessibilityIdentifier("kiri.capture.now")
        separator.boxType = .separator
        record.target = self
        record.action = #selector(begin)
        record.setAccessibilityIdentifier("kiri.shortcut.record")
        for (options, key) in [(shortcutOptions, Setting.shortcut), (accessOptions, .agentEnabled)] {
            options.isBordered = false
            (options.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            options.imagePosition = .imageOnly
            options.setAccessibilityIdentifier("kiri.\(key.rawValue).options")
        }
        allow.target = self
        allow.action = #selector(changeAccess)
        allow.setAccessibilityIdentifier("kiri.agent.capture")
        allow.controlSize = .small
        allow.sizeToFit()
        permissionNote.font = .systemFont(ofSize: 11)
        permissionNote.textColor = .secondaryLabelColor
        permissionNote.setAccessibilityIdentifier("kiri.permission.note")
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        for (button, name) in [(keyboard, "keyboard"), (shottr, "shottr")] {
            button.target = self
            button.action = #selector(openShortcutSettings(_:))
            button.isBordered = false
            button.setAccessibilityIdentifier("kiri.shortcut.\(name)")
        }
        retry.target = self
        retry.action = #selector(tryAgain)
        retry.setAccessibilityIdentifier("kiri.shortcut.retry")
        language.target = self
        language.action = #selector(changeLanguage)
        language.setAccessibilityIdentifier("kiri.language")
        for item in [statusIcon, status, runningNote, capture, separator, shortcutLabel, record, shortcutOptions,
                     detail, keyboard, shottr, retry, agents, allow, accessOptions, permissionNote, languageLabel, language,
                     updates] {
            contentView?.addSubview(item)
        }
        localize()
    }

    @objc private func changeLanguage() {
        L10n.select(language.selectedItem?.representedObject as? String, in: defaults)
        localize()
    }

    func localize() {
        contentView?.userInterfaceLayoutDirection = UILayout.direction
        for view in contentView?.subviews ?? [] { UILayout.orient(view) }
        status.stringValue = L("Kiri is running")
        runningNote.stringValue = L("You can close this window anytime")
        capture.imagePosition = L10n.rtl ? .imageRight : .imageLeft
        capture.title = L("Take screenshot")
        shortcutLabel.stringValue = L("Capture shortcut")
        record.toolTip = L("Record shortcut")
        shortcutOptions.setAccessibilityLabel(L("Shortcut settings"))
        agents.stringValue = L("Allow agent screenshots")
        accessOptions.setAccessibilityLabel(L("Agent screenshot settings"))
        allow.setAccessibilityLabel(agents.stringValue)
        allow.toolTip = L("Let local tools list windows and take screenshots using Kiri’s permissions")
        permissionNote.stringValue = L("Allow screen recording in System Settings")
        for (button, text) in [(keyboard, L("Keyboard shortcuts…")), (shottr, L("Shottr settings…"))] {
            button.attributedTitle = NSAttributedString(
                string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.linkColor])
            button.setAccessibilityLabel(text)
        }
        retry.title = L("Retry")
        updates.localize()
        languageLabel.stringValue = L("Language")
        language.setAccessibilityLabel(languageLabel.stringValue)
        language.alignment = L10n.rtl ? .right : .left
        language.removeAllItems()
        language.menu?.userInterfaceLayoutDirection = UILayout.direction
        language.addItem(withTitle: L("Follow system"))
        language.menu?.addItem(.separator())
        for (code, name) in L10n.languages {
            language.addItem(withTitle: name)
            language.lastItem?.representedObject = code
            if code == L10n.overrideCode { language.select(language.lastItem) }
        }
        update(conflict: conflict)
    }

    private func options(_ button: NSPopUpButton, for state: SettingState) {
        let menu = NSMenu()
        menu.userInterfaceLayoutDirection = UILayout.direction
        menu.autoenablesItems = false
        let icon = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        icon.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: button.accessibilityLabel())
        let source = state.saved == nil ? L("Default") : L("Custom")
        button.toolTip = "\(source) · \(state.value.label)"
        func add(_ title: String, _ edit: SettingEdit, enabled: Bool) {
            let item = menu.addItem(withTitle: title, action: #selector(selectOption(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.representedObject = PendingEdit(key: state.key, edit: edit, revision: state.revision)
            item.setAccessibilityIdentifier("kiri.\(state.key.rawValue).\(edit.name)")
        }
        let previous = state.previous?.label ?? L("Default") + " · " + state.key.fallback.label
        add(state.canUndo ? L("Undo change") + " (\(previous))" : L("Undo change"), .undo, enabled: state.canUndo)
        add(L("Reset to default") + " (\(state.key.fallback.label))", .reset, enabled: state.saved != nil)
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
            layoutControls()
        case .shortcut:
            update(conflict: nil)
        }
    }

    func present() {
        if !isVisible { updates.prepareForDisplay() }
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
        record.setAccessibilityLabel(shortcutLabel.stringValue + ", " + record.title)
        options(shortcutOptions, for: shortcutState)
        refresh(.agentEnabled)
        if let conflict {
            detail.stringValue =
                L("%@ is already in use. Choose another shortcut or free it in settings.", L10n.leftToRight(conflict.name))
        }
        setGuidance(visible: conflict != nil, canRetry: conflict != nil)
    }

    private func setGuidance(visible: Bool, canRetry: Bool) {
        detail.isHidden = !visible
        retry.isHidden = !canRetry
        keyboard.isHidden = !canRetry
        shottr.isHidden = !canRetry || !hasShottr
        layoutControls()
    }

    private func layoutControls() {
        let recordWidth = max(148, ceil(record.intrinsicContentSize.width) + 10)
        let languageWidth = max(176, ceil(language.intrinsicContentSize.width) + 10)
        let width = ceil(max(
            432, max(status.intrinsicContentSize.width, runningNote.intrinsicContentSize.width) + 88,
            shortcutLabel.intrinsicContentSize.width + recordWidth + 90,
            languageLabel.intrinsicContentSize.width + languageWidth + 56,
            agents.intrinsicContentSize.width + allow.frame.width + 92, capture.intrinsicContentSize.width + 40))
        let inner = width - 40
        let noteHeight = permissionNote.isHidden ? 0 : permissionNote.wrappedHeight(width: inner - 64) + 3
        let detailHeight = detail.isHidden ? 0 : detail.wrappedHeight(width: inner) + 8
        let retryWidth = max(76, ceil(retry.intrinsicContentSize.width) + 8)
        let links = [keyboard, shottr].filter { !$0.isHidden }
        let linkWidths = links.map { ceil($0.attributedTitle.size().width) + 6 }
        let wrapLinks = linkWidths.reduce(0, +) + retryWidth + 24 > inner
        let actionsHeight: CGFloat = retry.isHidden ? 0 : (wrapLinks ? 64 : 36)
        let footer: CGFloat = 52
        let height = 276 + footer + noteHeight + detailHeight + actionsHeight
        let size = NSSize(width: width, height: height)
        if contentView?.bounds.size != size {
            let old = frame
            setContentSize(size)
            if isVisible {
                let origin = NSPoint(x: round(old.midX - frame.width / 2), y: old.maxY - frame.height)
                setFrame(constrainFrameRect(NSRect(origin: origin, size: frame.size), to: screen), display: true)
            }
        }
        func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = UILayout.frame(NSRect(x: x, y: y, width: w, height: h), in: width)
        }
        place(statusIcon, 18, height - 56, 36, 36)
        place(status, 62, height - 38, width - 82, 24)
        place(runningNote, 62, height - 60, width - 82, 22)
        place(capture, 16, height - 112, width - 32, 40)
        place(separator, 20, height - 128, inner, 1)
        place(shortcutLabel, 20, height - 168, inner - recordWidth - 48, 22)
        place(record, width - 48 - recordWidth, height - 174, recordWidth, 34)
        place(shortcutOptions, width - 44, height - 169, 24, 24)
        let agentY = 78 + noteHeight + footer
        place(detail, 20, agentY + 21 + actionsHeight, inner, max(0, detailHeight - 8))
        place(retry, width - 20 - retryWidth, agentY + 17, retryWidth, 32)
        var x: CGFloat = 18
        for (link, w) in zip(links, linkWidths) {
            place(link, x, agentY + 21 + (wrapLinks ? 30 : 0), w, 24)
            x += w + 10
        }
        place(agents, 20, agentY - 11, inner - allow.frame.width - 42, 22)
        place(allow, width - 54 - allow.frame.width, round(agentY - allow.frame.height / 2),
              allow.frame.width, allow.frame.height)
        place(accessOptions, width - 44, agentY - 12, 24, 24)
        place(permissionNote, 20, footer + 66, inner - 64, max(0, noteHeight - 3))
        place(languageLabel, 20, footer + 23, inner - languageWidth - 12, 22)
        place(language, width - 20 - languageWidth, footer + 18, languageWidth, 32)
        place(updates, 20, 0, inner, footer)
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
        record.title = L("Press shortcut")
        detail.stringValue = L("Use ⌃, ⌥ or ⌘ with a letter or number. Press Esc to cancel.")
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
            detail.stringValue = L("Settings changed. Check the current value and try again.")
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
