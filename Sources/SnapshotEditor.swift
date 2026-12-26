import AppKit

extension Session {
    func editSnapshot(on screen: NSScreen?, copy: PreviewCopy? = nil) {
        guard let art, !finished, editor == nil else { return }
        // Retain the original source for every crop reachable through undo and redo.
        let used = (past + future).reduce(art.rect) { $0.union($1.rect) }
        let layers = single.map { [$0] } ?? screens.filter { $0.rect.intersects(used) }
        guard let first = layers.first else { return }
        let bounds: CGRect
        if let windowBounds, windowBounds.contains(used) {
            bounds = windowBounds
        } else {
            bounds = layers.reduce(CGRect.null) { $0.union($1.rect) }.intersection(desktop)
        }
        for panel in panels { panel.close() }
        bar = Toolbar(self, includesExport: false)
        let window = SnapshotEditor(
            canvas: Canvas(first, self), toolbar: bar, layers: layers, source: bounds, crop: art.rect,
            screen: screen)
        panels = [window]
        window.copied = copy
        self.art?.selection = nil
        tool = .select
        refresh()
        restoreEditor()
    }
}

// The canvas and all marks stay in the frozen source's coordinate system.
// Only the mapping from the canvas to the window changes when fitting or cropping.
@MainActor final class SnapshotEditor: CanvasPanel, NSWindowDelegate {
    let layers: [Display]
    let sourceBounds: CGRect
    var copied: PreviewCopy?
    var writing = false
    private(set) var canvasUnit: CGFloat = 1
    private let copyButton = NSButton()
    private let fitButton = NSButton()
    private let cancelButton = NSButton()
    private let saveButton = NSButton()
    private var fitOriginal = false

    init(canvas: Canvas, toolbar: Toolbar, layers: [Display], source: CGRect, crop: CGRect, screen: NSScreen?)
    {
        self.layers = layers
        sourceBounds = source
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let maxWidth = min(1080, area.width - 48)
        let maxHeight = min(820, area.height - 100)
        let fit = min(1, (maxWidth - 64) / crop.width, (maxHeight - 120) / crop.height)
        let size = NSSize(
            width: min(maxWidth, max(774, ceil(crop.width * fit) + 64)),
            height: min(maxHeight, max(328, ceil(crop.height * fit) + 120)))
        super.init(
            canvas: canvas, rect: CGRect(origin: .zero, size: size), style: [.titled, .closable, .resizable])
        title = "Preview"
        titlebarAppearsTransparent = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = NSSize(width: min(756, size.width), height: min(260, size.height))
        setFrameOrigin(NSPoint(x: round(area.midX - frame.width / 2), y: round(area.midY - frame.height / 2)))
        setAccessibilityIdentifier("kiri.editor")
        let body = contentView!
        canvas.clipsToBounds = true
        canvas.setAccessibilityIdentifier("kiri.editor.canvas")
        body.addSubview(canvas)
        body.addSubview(toolbar)
        for (button, action, id) in [
            (copyButton, #selector(copySelection), "copy"), (fitButton, #selector(toggleFit), "fit"),
            (cancelButton, #selector(cancelOperation(_:)), "cancel"), (saveButton, #selector(saveAs), "save"),
        ] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.setAccessibilityIdentifier("kiri.preview.\(id)")
            body.addSubview(button)
        }
        copyButton.imagePosition = .imageLeading
        copyButton.imageHugsTitle = true
        copyButton.toolTip = "Copy · ⌘C"
        fitButton.imagePosition = .imageOnly
        fitButton.bezelStyle = .toolbar
        fitButton.isBordered = false
        cancelButton.title = "Cancel"
        saveButton.title = "Save…"
        saveButton.keyEquivalent = "\r"
        saveButton.toolTip = "Save PNG · ⌘S"
        delegate = self
    }

    override func cancelOperation(_ sender: Any?) {
        guard !writing, attachedSheet == nil else { return }
        canvas.session?.finish()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !writing && attachedSheet == nil }

    func windowWillClose(_ notification: Notification) {
        guard let session = canvas.session, !session.finished else { return }
        session.panels.removeAll()
        session.finish()
    }

    func windowDidResize(_ notification: Notification) { layoutCanvas() }
    func windowDidBecomeKey(_ notification: Notification) { updateCopyButton() }

    func refresh() {
        guard let session = canvas.session, let art = session.art else { return }
        session.bar.isHidden = false
        session.bar.update()
        fitButton.isHidden = art.rect == sourceBounds
        if fitButton.isHidden { fitOriginal = false }
        let symbol = fitOriginal ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        fitButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        fitButton.toolTip = fitOriginal ? "Fit Selection" : "Fit Original"
        fitButton.setAccessibilityLabel(fitButton.toolTip)
        updateCopyButton()
        updateDimensions()
        layoutCanvas()
    }

    func updateCopyButton() {
        guard let session = canvas.session, let art = session.art else { return }
        let current =
            copied.map { $0.changeCount == session.clipboard.changeCount && $0.matches(art) } == true
            && session.field == nil
        copyButton.title = current ? "Copied" : "Copy"
        copyButton.image = NSImage(
            systemSymbolName: current ? "checkmark.circle.fill" : "doc.on.doc", accessibilityDescription: nil)
        copyButton.contentTintColor = current ? .systemGreen : .labelColor
        copyButton.isBordered = !current
        copyButton.setAccessibilityLabel(current ? "Copied, copy again" : "Copy")
    }

    func updateDimensions() {
        guard let session = canvas.session, let art = session.art else { return }
        let density = session.single?.scale ?? art.scale(on: session.screens)
        let size =
            "\(Int((art.rect.width * density).rounded())) × \(Int((art.rect.height * density).rounded()))"
        if subtitle != size { subtitle = size }
    }

    @objc private func toggleFit() {
        fitOriginal.toggle()
        refresh()
    }

    func resetCrop() {
        guard let session = canvas.session, var art = session.art, art.rect != sourceBounds else { return }
        art.rect = sourceBounds
        art.selection = nil
        session.change(art)
    }

    private func layoutCanvas() {
        guard let body = contentView, let session = canvas.session, let art = session.art else { return }
        let area = body.bounds
        let bar = session.bar
        bar.setFrameOrigin(CGPoint(x: round(area.midX - bar.frame.width / 2), y: 16))
        copyButton.frame = CGRect(x: 14, y: 20, width: 96, height: 32)
        fitButton.frame = CGRect(x: 116, y: 20, width: 32, height: 32)
        saveButton.frame = CGRect(x: area.width - 94, y: 20, width: 78, height: 32)
        cancelButton.frame = saveButton.frame.offsetBy(dx: -82, dy: 0)

        // Keep small captures legible. The dimmed margin is part of the frozen
        // source, so an edge can be dragged outward without entering a mode.
        let region = fitOriginal ? sourceBounds : art.rect
        let zoom = min(2, (area.width - 72) / region.width, (area.height - 128) / region.height)
        guard zoom > 0 else { return }
        canvasUnit = 1 / zoom
        let pad = 24 * canvasUnit
        let viewport = region.insetBy(dx: -pad, dy: -pad)
        let width = viewport.width * zoom
        let height = viewport.height * zoom
        let frame = CGRect(
            x: round(area.midX - width / 2), y: round(area.midY + 28 - height / 2),
            width: width, height: height)
        guard canvas.viewport != viewport || canvas.frame != frame else { return }
        canvas.viewport = viewport
        canvas.frame = frame
        canvas.bounds = CGRect(origin: .zero, size: viewport.size)
        canvas.needsDisplay = true
    }
}
