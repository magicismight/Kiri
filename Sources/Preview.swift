import AppKit

extension Session {
    // Only the canvas gesture opens this panel. Direct copy, save and agent exports stay independent.
    func previewSelection() {
        guard !finished, preview == nil, !App.shared.busy, let art else { return }
        guard let image = art.render(screens, window: single) else {
            restoreEditor(error: CocoaError(.fileWriteUnknown))
            return
        }
        do {
            let copy = try CopiedPNG.write(image, to: clipboard)
            let screen = currentPanel?.screen ?? NSScreen.main
            let window = PreviewPanel(session: self, image: image, copy: copy, screen: screen)
            preview = window
            for panel in panels { panel.orderOut(nil) }
            window.makeKeyAndOrderFront(nil)
        } catch {
            restoreEditor(error: error)
        }
    }

    func closePreview() {
        let window = preview
        preview = nil
        window?.close()
    }
}

@MainActor final class PreviewPanel: NSPanel, NSWindowDelegate {
    private weak var session: Session?
    private let copy: CopiedPNG
    private let picture = NSImageView()
    private let controls = NSStackView()
    private var writing = false
    override var canBecomeKey: Bool { true }

    init(session: Session, image: CGImage, copy: CopiedPNG, screen: NSScreen?) {
        self.session = session
        self.copy = copy
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let maxWidth = min(880, area.width - 48)
        let maxHeight = min(700, area.height - 104)
        let density = screen?.backingScaleFactor ?? 1
        let natural = NSSize(width: CGFloat(image.width) / density, height: CGFloat(image.height) / density)
        let scale = min(1, (maxWidth - 32) / natural.width, (maxHeight - 74) / natural.height)
        let width = min(maxWidth, max(428, ceil(natural.width * scale) + 32))
        let height = min(maxHeight, max(186, ceil(natural.height * scale) + 74))
        let size = NSSize(width: width, height: height)
        super.init(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        delegate = self
        title = "Preview"
        titlebarAppearsTransparent = true
        contentMinSize = NSSize(width: min(408, width), height: min(148, height))
        setFrameOrigin(NSPoint(x: round(area.midX - frame.width / 2), y: round(area.midY - frame.height / 2)))
        setAccessibilityIdentifier("kiri.preview")

        let body = contentView!
        picture.image = NSImage(cgImage: image, size: natural)
        picture.imageScaling = .scaleProportionallyDown
        picture.setAccessibilityLabel("Screenshot, \(image.width) by \(image.height) pixels")
        picture.setAccessibilityIdentifier("kiri.preview.image")
        picture.frame = CGRect(x: 16, y: 60, width: width - 32, height: height - 74)
        picture.autoresizingMask = [.width, .height]
        body.addSubview(picture)

        let copied = NSTextField(labelWithString: "Copied")
        copied.textColor = .secondaryLabelColor
        copied.font = .systemFont(ofSize: 13, weight: .medium)
        let tick = NSImageView(
            image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)!)
        tick.contentTintColor = .systemGreen
        tick.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        let status = NSStackView(views: [tick, copied])
        status.spacing = 5
        status.setAccessibilityIdentifier("kiri.preview.status")
        body.addSubview(status)

        controls.spacing = 8
        body.addSubview(controls)
        func add(_ title: String, _ action: Selector, _ identifier: String) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.setAccessibilityIdentifier("kiri.preview.\(identifier)")
            controls.addArrangedSubview(button)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
            return button
        }
        _ = add("Edit", #selector(edit), "edit")
        _ = add("Cancel", #selector(cancelOperation(_:)), "cancel")
        let save = add("Save…", #selector(saveAs), "save")
        save.keyEquivalent = "\r"
        save.toolTip = "Save PNG · ⌘S"
        status.translatesAutoresizingMaskIntoConstraints = false
        controls.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            controls.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -16),
            controls.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -16),
            status.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 18),
            status.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
        ])
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, !writing,
            event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
        {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "s": saveAs()
            case "c":
                if let session {
                    do { try copy.publish(to: session.clipboard) } catch {
                        NSAlert(error: error).beginSheetModal(for: self)
                    }
                }
            case "w": cancelOperation(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc private func edit() {
        guard !writing, attachedSheet == nil, let session else { return }
        session.closePreview()
        session.restoreEditor()
    }

    override func cancelOperation(_ sender: Any?) {
        guard !writing, attachedSheet == nil else { return }
        session?.finish()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !writing && attachedSheet == nil }

    func windowWillClose(_ notification: Notification) {
        guard let session, session.preview === self else { return }
        session.preview = nil
        session.finish()
    }

    @objc private func saveAs() {
        guard !writing, attachedSheet == nil, let session else { return }
        let dialog = session.savePanel()
        dialog.beginSheetModal(for: self) { [weak self] result in
            guard result == .OK, let self, let url = dialog.url else { return }
            Task { await self.save(to: url) }
        }
    }

    func save(to url: URL) async {
        guard !writing, let session, session.preview === self else { return }
        writing = true
        App.shared.busy = true
        defer {
            writing = false
            App.shared.busy = false
        }
        do {
            try await copy.save(to: url)
            session.finish()
        } catch {
            if !session.finished { NSAlert(error: error).beginSheetModal(for: self, completionHandler: nil) }
        }
    }
}
