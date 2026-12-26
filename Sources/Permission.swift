import AppKit

@MainActor final class AppTile: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    private let subtitle = NSTextField(labelWithString: "Drag to System Settings")
    private let direction = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        updateColors()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Kiri")
        setAccessibilityIdentifier("kiri.permission.drag")
        let symbol = NSImageView(image: icon)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        symbol.frame = NSRect(x: 10, y: 9, width: 50, height: 50)
        let title = NSTextField(labelWithString: "Kiri")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.frame = NSRect(x: 68, y: 33, width: 190, height: 21)
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.frame = NSRect(x: 68, y: 13, width: 212, height: 18)
        direction.contentTintColor = .controlAccentColor
        direction.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        direction.frame = NSRect(x: 276, y: 20, width: 28, height: 28)
        for child in [symbol, title, subtitle, direction] { addSubview(child) }
        update(assisting: false)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
    private func updateColors() {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.065).cgColor
        layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
    }
    func update(assisting: Bool) {
        subtitle.stringValue = assisting ? "Drag to the list, then turn it on." : "Drag to System Settings"
        direction.image = NSImage(
            systemSymbolName: assisting ? "arrow.up" : "hand.draw", accessibilityDescription: nil)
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
    private let tile = AppTile(frame: NSRect(x: 20, y: 76, width: 320, height: 68))
    private var assisting = false
    private var lastSettingsFrame: CGRect?

    private let hasAccess: () -> Bool

    init(hasAccess: @escaping () -> Bool = CGPreflightScreenCaptureAccess) {
        self.hasAccess = hasAccess
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 252),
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
        header.font = .systemFont(ofSize: 21, weight: .bold)
        header.frame = NSRect(x: 20, y: 190, width: 320, height: 29)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        detail.frame = NSRect(x: 20, y: 150, width: 320, height: 38)
        let open = NSButton(title: "Open Settings", target: self, action: #selector(showSettings))
        open.bezelStyle = .rounded
        open.controlSize = .large
        open.keyEquivalent = "\r"
        open.frame = NSRect(x: 202, y: 17, width: 142, height: 38)
        open.setAccessibilityIdentifier("kiri.permission.settings")
        let check = NSButton(title: "Test Capture", target: self, action: #selector(checkPermission))
        check.bezelStyle = .rounded
        check.controlSize = .large
        check.frame = NSRect(x: 63, y: 17, width: 132, height: 38)
        check.setAccessibilityIdentifier("kiri.permission.test")
        let more = NSButton(
            image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More Options")!,
            target: self, action: #selector(options))
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        more.frame = NSRect(x: 14, y: 18, width: 36, height: 36)
        more.setAccessibilityIdentifier("kiri.permission.more")
        for view in [header, detail, tile, open, check, more] { contentView?.addSubview(view) }
    }

    @objc private func options(_ sender: NSButton) {
        let menu = NSMenu()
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
            : "Add Kiri to Screen & System Audio Recording, then turn on its switch."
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
        tile.update(assisting: active)
        setContentSize(active ? NSSize(width: 344, height: 108) : NSSize(width: 360, height: 252))
        tile.setFrameOrigin(active ? CGPoint(x: 12, y: 12) : CGPoint(x: 20, y: 76))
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
