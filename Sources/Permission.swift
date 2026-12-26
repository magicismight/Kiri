import AppKit

@MainActor final class AppTile: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    private let subtitle = NSTextField(labelWithString: "Drag to System Settings")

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
        let symbol = NSImageView(image: icon)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        symbol.frame = NSRect(x: 12, y: 12, width: 40, height: 40)
        let title = NSTextField(labelWithString: "Kiri")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.frame = NSRect(x: 64, y: 32, width: 190, height: 18)
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = NSRect(x: 64, y: 13, width: 212, height: 18)
        for child in [symbol, title, subtitle] { addSubview(child) }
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
        subtitle.stringValue = assisting ? "Drag to the list, then turn it on." : "Drag to System Settings"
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
        setAccessibilityLabel("Kiri Screen Capture Access")
        let header = NSTextField(labelWithString: "Allow Screen Capture")
        header.font = .systemFont(ofSize: 17, weight: .semibold)
        header.frame = NSRect(x: 20, y: 176, width: 360, height: 24)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        detail.frame = NSRect(x: 20, y: 136, width: 360, height: 36)
        let open = NSButton(title: "Open Settings", target: self, action: #selector(showSettings))
        open.bezelStyle = .rounded
        open.controlSize = .regular
        open.keyEquivalent = "\r"
        open.frame = NSRect(x: 260, y: 15, width: 124, height: 36)
        open.setAccessibilityIdentifier("kiri.permission.settings")
        let check = NSButton(title: "Test Capture", target: self, action: #selector(checkPermission))
        check.bezelStyle = .rounded
        check.controlSize = .regular
        check.frame = NSRect(x: 142, y: 15, width: 114, height: 36)
        check.setAccessibilityIdentifier("kiri.permission.test")
        let more = NSButton(
            image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More Options")!,
            target: self, action: #selector(options))
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        more.frame = NSRect(x: 16, y: 15, width: 36, height: 36)
        more.setAccessibilityIdentifier("kiri.permission.more")
        dismiss.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        dismiss.imagePosition = .imageOnly
        dismiss.isBordered = false
        dismiss.target = self
        dismiss.action = #selector(performClose(_:))
        dismiss.frame = NSRect(x: 284, y: 20, width: 24, height: 24)
        dismiss.isHidden = true
        for view in [header, detail, tile, open, check, more, dismiss] { contentView?.addSubview(view) }
    }

    @objc private func options(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Image…", action: #selector(App.openImage), keyEquivalent: "o").target =
            App.shared
        menu.addItem(withTitle: "Show in Finder", action: #selector(reveal), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Change Shortcut", action: #selector(App.showPreferences), keyEquivalent: "")
            .target = App.shared
        menu.popUp(positioning: nil, at: .zero, in: sender)
    }

    func present(retry: Bool = false) {
        setAssisting(false)
        detail.stringValue =
            retry
            ? "Already enabled? Remove Kiri from the list, then drag it back and turn it on."
            : "Turn on Kiri in Screen & System Audio Recording."
        if !isVisible { center() }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        watchForGrant()
    }

    private func setAssisting(_ active: Bool) {
        guard active != assisting else { return }
        assisting = active
        lastSettingsFrame = nil
        for view in contentView?.subviews ?? [] where view !== tile { view.isHidden = active }
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = active
        }
        dismiss.isHidden = !active
        tile.update(assisting: active)
        setContentSize(active ? NSSize(width: 320, height: 64) : NSSize(width: 400, height: 236))
        tile.frame =
            active ? NSRect(x: 0, y: 0, width: 320, height: 64) : NSRect(x: 20, y: 68, width: 360, height: 64)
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
        let x = min(visible.maxX - frame.width - 10, max(visible.minX + 10, settings.maxX - frame.width - 16))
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
