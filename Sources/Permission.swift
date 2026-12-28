import AppKit

@MainActor final class AppTile: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    private let subtitle = NSTextField(wrappingLabelWithString: "")
    private let title = NSTextField(labelWithString: "Kiri")
    private let symbol = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        updateColors()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Kiri")
        setAccessibilityIdentifier("kiri.permission.drag")
        symbol.image = icon
        symbol.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        for child in [symbol, title, subtitle] {
            UILayout.orient(child)
            addSubview(child)
        }
        update(assisting: false)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
    private func updateColors() {
        layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.065).cgColor
    }
    func update(assisting: Bool) {
        subtitle.stringValue = assisting ? L("Drag Kiri to the list, then turn it on") : L("Drag to System Settings")
        let width = bounds.width
        let textWidth = width - (assisting ? 106 : 78)
        let h = subtitle.wrappedHeight(width: textWidth)
        let height = max(64, h + 44)
        setFrameSize(NSSize(width: width, height: height))
        let y = round((height - h - 22) / 2)
        symbol.frame = UILayout.frame(NSRect(x: 12, y: (height - 40) / 2, width: 40, height: 40), in: width)
        title.frame = UILayout.frame(NSRect(x: 64, y: y + h + 2, width: textWidth, height: 20), in: width)
        subtitle.frame = UILayout.frame(NSRect(x: 64, y: y, width: textWidth, height: h), in: width)
        setAccessibilityHelp(subtitle.stringValue)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let drag = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        let p = convert(event.locationInWindow, from: nil)
        drag.setDraggingFrame(NSRect(x: p.x - 32, y: p.y - 32, width: 64, height: 64), contents: icon)
        beginDraggingSession(with: [drag], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .copy }
}

@MainActor final class PermissionPanel: NSPanel {
    var onTrial: (() -> Void)?
    private var recheck: Task<Void, Never>?
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let tile = AppTile(frame: NSRect(x: 20, y: 68, width: 360, height: 64))
    private let dismiss = NSButton()
    private let header = NSTextField(labelWithString: L("Allow screen capture"))
    private let open = NSButton()
    private let check = NSButton()
    private let more = NSButton()
    private var assisting = false
    private var lastSettingsFrame: CGRect?

    private let hasAccess: () -> Bool

    init(hasAccess: @escaping () -> Bool = CGPreflightScreenCaptureAccess) {
        self.hasAccess = hasAccess
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 236),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        setAccessibilityLabel(L("Allow screen capture"))
        header.font = .systemFont(ofSize: 17, weight: .semibold)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        open.title = L("Open settings")
        open.bezelStyle = .rounded
        open.keyEquivalent = "\r"
        open.target = self
        open.action = #selector(showSettings)
        open.setAccessibilityIdentifier("kiri.permission.settings")
        check.title = L("Test capture")
        check.bezelStyle = .rounded
        check.target = self
        check.action = #selector(checkPermission)
        check.setAccessibilityIdentifier("kiri.permission.test")
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: L("More actions"))
        more.imagePosition = .imageOnly
        more.target = self
        more.action = #selector(options)
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        more.setAccessibilityIdentifier("kiri.permission.more")
        dismiss.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Close"))
        dismiss.imagePosition = .imageOnly
        dismiss.isBordered = false
        dismiss.target = self
        dismiss.action = #selector(performClose(_:))
        for view in [header, detail, tile, open, check, more, dismiss] {
            UILayout.orient(view)
            contentView?.addSubview(view)
        }
        detail.stringValue = L("Turn on Kiri in Screen & System Audio Recording")
        setAssisting(false)
    }

    @objc private func options(_ sender: NSButton) {
        let menu = NSMenu()
        menu.userInterfaceLayoutDirection = UILayout.direction
        menu.addItem(withTitle: L("Open image…"), action: #selector(App.openImage), keyEquivalent: "o").target =
            App.shared
        menu.addItem(withTitle: L("Show in Finder"), action: #selector(reveal), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Change shortcut"), action: #selector(App.showPreferences), keyEquivalent: "")
            .target = App.shared
        menu.popUp(positioning: nil, at: .zero, in: sender)
    }

    func present(retry: Bool = false) {
        detail.stringValue =
            retry
            ? L("Already enabled? Remove Kiri from the list, then drag it back and turn it on.")
            : L("Turn on Kiri in Screen & System Audio Recording")
        setAssisting(false)
        if !isVisible { center() }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        watchForGrant()
    }

    private func setAssisting(_ active: Bool) {
        assisting = active
        lastSettingsFrame = nil
        for view in contentView?.subviews ?? [] where view !== tile { view.isHidden = active }
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = active
        }
        dismiss.isHidden = !active
        let openWidth = max(124, ceil(open.intrinsicContentSize.width) + 8)
        let checkWidth = max(114, ceil(check.intrinsicContentSize.width) + 8)
        let width: CGFloat = active ? 340 : max(420, openWidth + checkWidth + 102, header.intrinsicContentSize.width + 44)
        tile.frame = NSRect(x: active ? 0 : 20, y: active ? 0 : 66, width: active ? width : width - 40, height: 64)
        tile.update(assisting: active)
        if active {
            setContentSize(tile.frame.size)
            dismiss.frame = UILayout.frame(NSRect(x: width - 36, y: tile.frame.midY - 12, width: 24, height: 24), in: width)
            return
        }
        let h = detail.wrappedHeight(width: width - 40)
        detail.frame = NSRect(x: 20, y: tile.frame.maxY + 12, width: width - 40, height: h)
        header.frame = NSRect(x: 20, y: detail.frame.maxY + 6, width: width - 40, height: 28)
        setContentSize(NSSize(width: width, height: header.frame.maxY + 36))
        let openX = width - 16 - openWidth
        open.frame = UILayout.frame(NSRect(x: openX, y: 15, width: openWidth, height: 36), in: width)
        check.frame = UILayout.frame(NSRect(x: openX - 6 - checkWidth, y: 15, width: checkWidth, height: 36), in: width)
        more.frame = UILayout.frame(NSRect(x: 16, y: 15, width: 36, height: 36), in: width)
    }

    // Follow the Settings window while it moves. Keep its list and switches reachable.
    private func followSettings() {
        guard assisting, let height = NSScreen.screens.first?.frame.height,
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
                .first?.processIdentifier,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
            let item = windows.first(where: {
                ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
            }),
            let bounds = item[kCGWindowBounds as String] as? NSDictionary,
            let raw = CGRect(dictionaryRepresentation: bounds)
        else { return }
        let settings = raw.flip(height)
        guard lastSettingsFrame != settings,
            let visible = NSScreen.screens.first(where: {
                $0.frame.contains(CGPoint(x: settings.midX, y: settings.midY))
            })?.visibleFrame
        else { return }
        lastSettingsFrame = settings
        let edge = L10n.rtl ? settings.minX + 16 : settings.maxX - frame.width - 16
        let x = min(visible.maxX - frame.width - 10, max(visible.minX + 10, edge))
        let below = settings.minY - frame.height - 8
        let y = below >= visible.minY + 8 ? below : settings.minY + 12
        setFrameOrigin(CGPoint(x: x, y: min(visible.maxY - frame.height - 8, max(visible.minY + 8, y))))
    }

    func dismissIfGranted() {
        if isVisible && hasAccess() { orderOut(nil) }
    }

    private func watchForGrant() {
        recheck?.cancel()
        // Only check during onboarding. No permission polling while idle.
        recheck = Task { [weak self] in
            for _ in 0..<90 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.isVisible else { return }
                self.followSettings()
                self.dismissIfGranted()
            }
        }
    }

    override func orderOut(_ sender: Any?) {
        recheck?.cancel()
        recheck = nil
        super.orderOut(sender)
    }

    override func close() {
        recheck?.cancel()
        recheck = nil
        super.close()
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    @objc private func showSettings() {
        setAssisting(true)
        if let screen = screen?.visibleFrame {
            setFrameOrigin(CGPoint(x: screen.midX - frame.width / 2, y: screen.minY + 18))
        }
        watchForGrant()
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
    @objc private func checkPermission() { onTrial?() }
}
