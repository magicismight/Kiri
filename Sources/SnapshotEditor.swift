import AppKit

extension Session {
    func editSnapshot(on screen: NSScreen?) {
        guard let art, !finished else { return }
        if editor == nil {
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
        }
        closePreview()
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
    private var cropStart: Artwork? {
        didSet { updateControls() }
    }
    var isCropping: Bool { cropStart != nil }
    private(set) var canvasUnit: CGFloat = 1
    private let cropButton = NSButton()
    private let doneButton = NSButton()
    private let cancelButton = NSButton()
    private let dimensions = NSTextField(labelWithString: "")

    init(canvas: Canvas, toolbar: Toolbar, layers: [Display], source: CGRect, crop: CGRect, screen: NSScreen?)
    {
        self.layers = layers
        sourceBounds = source
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let maxWidth = min(1080, area.width - 48)
        let maxHeight = min(820, area.height - 100)
        let fit = min(1, (maxWidth - 40) / crop.width, (maxHeight - 92) / crop.height)
        let size = NSSize(
            width: min(maxWidth, max(680, ceil(crop.width * fit) + 40)),
            height: min(maxHeight, max(380, ceil(crop.height * fit) + 92)))
        super.init(
            canvas: canvas, rect: CGRect(origin: .zero, size: size), style: [.titled, .closable, .resizable])
        titlebarAppearsTransparent = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = NSSize(width: min(600, size.width), height: min(240, size.height))
        setFrameOrigin(NSPoint(x: round(area.midX - frame.width / 2), y: round(area.midY - frame.height / 2)))
        setAccessibilityIdentifier("kiri.editor")
        let body = contentView!
        canvas.clipsToBounds = true
        body.addSubview(canvas)
        body.addSubview(toolbar)
        dimensions.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        dimensions.textColor = .secondaryLabelColor
        dimensions.alignment = .center
        dimensions.setAccessibilityIdentifier("kiri.crop.dimensions")
        body.addSubview(dimensions)
        for (button, action) in [
            (cropButton, #selector(cropAction)), (cancelButton, #selector(cancelCrop)),
            (doneButton, #selector(done)),
        ] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            body.addSubview(button)
        }
        cancelButton.title = "Cancel"
        cancelButton.setAccessibilityIdentifier("kiri.crop.cancel")
        doneButton.keyEquivalent = "\r"
        updateControls()
        delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.session?.finish()
        return false
    }

    func windowDidResize(_ notification: Notification) { layoutCanvas() }

    func refresh() {
        guard let session = canvas.session else { return }
        session.bar.isHidden = isCropping
        if !isCropping { session.bar.update() }
        updateDimensions()
        layoutCanvas()
    }

    private func updateControls() {
        title = isCropping ? "Crop Screenshot" : "Edit Screenshot"
        cropButton.title = isCropping ? "Reset" : "Crop"
        cropButton.image = isCropping ? nil : NSImage(systemSymbolName: "crop", accessibilityDescription: nil)
        cropButton.imagePosition = isCropping ? .noImage : .imageLeading
        cropButton.setAccessibilityIdentifier(isCropping ? "kiri.crop.reset" : "kiri.editor.crop")
        doneButton.title = isCropping ? "Apply" : "Done"
        doneButton.setAccessibilityIdentifier(isCropping ? "kiri.crop.apply" : "kiri.editor.done")
        cancelButton.isHidden = !isCropping
        dimensions.isHidden = !isCropping
    }

    func updateDimensions() {
        guard isCropping, let session = canvas.session, let art = session.art else { return }
        let density = session.single?.scale ?? art.scale(on: session.screens)
        dimensions.stringValue =
            "\(Int((art.rect.width * density).rounded())) × \(Int((art.rect.height * density).rounded()))"
    }

    private func layoutCanvas() {
        guard let body = contentView, let session = canvas.session, let art = session.art else { return }
        let area = body.bounds
        let bar = session.bar
        bar.setFrameOrigin(CGPoint(x: round(area.midX - bar.frame.width / 2), y: 16))
        cropButton.frame = CGRect(x: 16, y: 20, width: 84, height: 32)
        doneButton.frame = CGRect(x: area.width - 100, y: 20, width: 84, height: 32)
        cancelButton.frame = doneButton.frame.offsetBy(dx: -90, dy: 0)
        dimensions.frame = CGRect(x: round(area.midX) - 90, y: 26, width: 180, height: 20)

        let region = isCropping ? sourceBounds : art.rect
        let zoom = min(2, (area.width - 40) / region.width, (area.height - 92) / region.height)
        guard zoom > 0 else { return }
        canvasUnit = 1 / zoom
        let pad = isCropping ? 10 * canvasUnit : 0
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

    @objc private func cropAction() {
        if isCropping { resetCrop() } else { beginCrop() }
    }

    func beginCrop() {
        guard !isCropping, let session = canvas.session, session.gesture == nil else { return }
        session.commitText()
        cropStart = session.art
        session.pick(.select)
    }

    func resetCrop() {
        guard isCropping, let session = canvas.session else { return }
        session.art?.rect = sourceBounds
        session.refresh()
    }

    @objc private func cancelCrop() { endCrop(apply: false) }

    func endCrop(apply: Bool) {
        guard let session = canvas.session, let original = cropStart, let current = session.art else {
            return
        }
        cropStart = nil
        session.art = original
        if apply && original.rect != current.rect {
            session.change(current)
        } else {
            session.refresh()
        }
    }

    @objc private func done() {
        guard let session = canvas.session, session.gesture == nil else { return }
        if isCropping {
            endCrop(apply: true)
        } else {
            session.commitText()
            session.previewSelection()
        }
    }
}
