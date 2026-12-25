import AppKit

@MainActor final class AppTile: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.11).cgColor
        let symbol = NSImageView(image: icon)
        symbol.frame = NSRect(x: 12, y: 10, width: 64, height: 64)
        addSubview(symbol)
        let title = NSTextField(labelWithString: "Kiri.app")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.frame = NSRect(x: 86, y: 43, width: 155, height: 23)
        addSubview(title)
        let sub = NSTextField(labelWithString: "拖入系统设置的应用列表")
        sub.textColor = .secondaryLabelColor
        sub.frame = NSRect(x: 86, y: 19, width: 175, height: 20)
        addSubview(sub)
        let grip = NSImageView(image: NSImage(systemSymbolName: "hand.draw", accessibilityDescription: "拖动")!)
        grip.contentTintColor = .systemBlue
        grip.frame = NSRect(x: 257, y: 29, width: 26, height: 26)
        addSubview(grip)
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
    private let detail = NSTextField(wrappingLabelWithString: "拖入后，打开 Kiri 的开关。")
    private let tile = AppTile(frame: NSRect(x: 20, y: 152, width: 300, height: 84))

    private let hasAccess: () -> Bool

    init(hasAccess: @escaping () -> Bool = CGPreflightScreenCaptureAccess) {
        self.hasAccess = hasAccess
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 344),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let header = NSTextField(labelWithString: "允许 Kiri 截取屏幕")
        header.font = .systemFont(ofSize: 21, weight: .bold)
        header.frame = NSRect(x: 20, y: 277, width: 302, height: 30)
        let caption = NSTextField(labelWithString: "屏幕与系统音频录制")
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = .secondaryLabelColor
        caption.frame = NSRect(x: 20, y: 250, width: 306, height: 20)
        detail.frame = NSRect(x: 20, y: 87, width: 300, height: 43)
        detail.textColor = .secondaryLabelColor
        let open = NSButton(title: "打开系统设置", target: self, action: #selector(showSettings))
        open.bezelStyle = .rounded
        open.controlSize = .large
        open.keyEquivalent = "\r"
        open.frame = NSRect(x: 167, y: 44, width: 156, height: 38)
        let check = NSButton(title: "试截", target: self, action: #selector(checkPermission))
        check.bezelStyle = .rounded
        check.controlSize = .large
        check.frame = NSRect(x: 16, y: 44, width: 145, height: 38)
        let locate = NSButton(title: "在访达中显示", target: self, action: #selector(reveal))
        locate.isBordered = false
        locate.font = .systemFont(ofSize: 12)
        locate.contentTintColor = .linkColor
        locate.frame = NSRect(x: 19, y: 14, width: 142, height: 21)
        let shortcut = NSButton(title: "更改快捷键", target: App.shared, action: #selector(App.showPreferences))
        shortcut.isBordered = false
        shortcut.font = .systemFont(ofSize: 12)
        shortcut.contentTintColor = .linkColor
        shortcut.frame = NSRect(x: 167, y: 14, width: 156, height: 21)
        for view in [header, caption, tile, detail, open, check, locate, shortcut] {
            contentView?.addSubview(view)
        }
    }

    func present(retry: Bool = false) {
        detail.stringValue =
            retry
            ? "开关已打开？请从列表移除旧的 Kiri，再拖入上方图标，按提示重新打开。"
            : "拖入后打开开关，按系统提示重新打开 Kiri。"
        if !isVisible { center() }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        watchForGrant()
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
        watchForGrant()
        if let screen = screen?.visibleFrame {
            setFrameTopLeftPoint(NSPoint(x: screen.minX + 16, y: screen.midY + frame.height / 2))
        }
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
    @objc private func checkPermission() { onTrial?() }
}
