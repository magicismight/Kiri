import AppKit

private extension String {
    @MainActor func widthForUI() -> CGFloat {
        ceil((self as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width)
    }
}

extension Session {
    func editSnapshot(on screen: NSScreen?, copy: PreviewCopy? = nil) {
        guard let art, !finished, editor == nil else { return }
        // Undo can expand the crop onto another display.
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
        bar = Toolbar(self, inPreview: true)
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

@MainActor final class SnapshotEditor: CanvasPanel, NSWindowDelegate {
    let layers: [Display]
    let sourceBounds: CGRect
    var copied: PreviewCopy?
    var writing = false
    private var isWritingOrDragging: Bool { writing || dragButton.isDragging }
    private var pixelSize: CGSize = .zero
    private(set) var canvasUnit: CGFloat = 1
    private let backdrop = NSView()
    private let images: [CALayer]
    private let divider = NSBox()
    private var copyWidth: CGFloat = 88
    private let copyButton = NSButton()
    let dragButton = PreviewDragButton()
    let viewMode = NSSegmentedControl(
        labels: [L("Selection"), L("Full image")], trackingMode: .selectOne, target: nil, action: nil)
    private let cancelButton = NSButton()
    private let saveButton = NSButton()

    init(canvas: Canvas, toolbar: Toolbar, layers: [Display], source: CGRect, crop: CGRect, screen: NSScreen?)
    {
        self.layers = layers
        images = layers.map { display in
            let layer = CALayer()
            layer.contents = display.image
            layer.contentsScale = display.scale
            return layer
        }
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
        title = L("Preview")
        titlebarAppearsTransparent = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        setFrameOrigin(NSPoint(x: round(area.midX - frame.width / 2), y: round(area.midY - frame.height / 2)))
        setAccessibilityIdentifier("kiri.editor")
        let body = contentView!
        canvas.clipsToBounds = true
        canvas.setAccessibilityIdentifier("kiri.editor.canvas")
        backdrop.wantsLayer = true
        backdrop.layer?.masksToBounds = true
        for image in images { backdrop.layer?.addSublayer(image) }
        body.addSubview(backdrop)
        body.addSubview(canvas)
        divider.boxType = .separator
        body.addSubview(divider)
        body.addSubview(toolbar)
        for (button, action, id) in [
            (copyButton, #selector(copySelection), "copy"),
            (cancelButton, #selector(cancelOperation(_:)), "cancel"), (saveButton, #selector(saveAs), "save"),
        ] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.setAccessibilityIdentifier("kiri.preview.\(id)")
            body.addSubview(button)
        }
        body.userInterfaceLayoutDirection = UILayout.direction
        for button in [copyButton, dragButton, saveButton, cancelButton] { UILayout.orient(button) }
        copyButton.imageHugsTitle = true
        copyButton.toolTip = L("Copy") + " · " + L10n.leftToRight("⌘C")
        dragButton.title = L("Drag")
        dragButton.bezelStyle = .rounded
        dragButton.image = NSImage(systemSymbolName: "circle.grid.3x3.fill", accessibilityDescription: nil)
        dragButton.symbolConfiguration = .init(scale: .small)
        dragButton.imagePosition = L10n.rtl ? .imageRight : .imageLeft
        dragButton.imageHugsTitle = true
        dragButton.toolTip = L("Drag the PNG to Finder or another app")
        dragButton.setAccessibilityIdentifier("kiri.preview.drag")
        dragButton.setAccessibilityHelp(dragButton.toolTip)
        body.addSubview(dragButton)
        UILayout.orient(viewMode)
        viewMode.controlSize = .small
        viewMode.segmentStyle = .rounded
        viewMode.segmentDistribution = .fillEqually
        viewMode.selectedSegment = 0
        viewMode.target = self
        viewMode.action = #selector(layoutCanvas)
        viewMode.setAccessibilityIdentifier("kiri.preview.fit")
        viewMode.setAccessibilityLabel(L("Preview zoom"))
        viewMode.toolTip = L("Zoom without changing the crop")
        let segmentWidth = max(L("Selection").widthForUI(), L("Full image").widthForUI()) + 22
        for index in 0..<2 { viewMode.setWidth(segmentWidth, forSegment: index) }
        viewMode.sizeToFit()
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = NSApp.userInterfaceLayoutDirection == .rightToLeft ? .left : .right
        let container = NSView(frame: NSRect(x: 0, y: 0, width: viewMode.frame.width + 14, height: 32))
        viewMode.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(viewMode)
        NSLayoutConstraint.activate([
            viewMode.centerXAnchor.constraint(equalTo: container.centerXAnchor, constant: accessory.layoutAttribute == .left ? 7 : -7),
            viewMode.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        accessory.view = container
        addTitlebarAccessoryViewController(accessory)
        cancelButton.title = L("Cancel")
        saveButton.title = L("Save…")
        saveButton.keyEquivalent = "\r"
        saveButton.toolTip = L("Save PNG") + " · " + L10n.leftToRight("⌘S")
        copyButton.imagePosition = L10n.rtl ? .imageRight : .imageLeft
        copyButton.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        for title in [L("Copy"), L("Copying…"), L("Copied")] {
            copyButton.title = title
            copyWidth = max(copyWidth, ceil(copyButton.intrinsicContentSize.width) + 6)
        }
        for button in [dragButton, saveButton, cancelButton] {
            button.setFrameSize(NSSize(width: max(78, ceil(button.intrinsicContentSize.width) + 6), height: 32))
        }
        let minWidth = max(540, actionWidth + 44, container.frame.width + L("Preview").widthForUI() + 206)
        contentMinSize = NSSize(width: min(minWidth, maxWidth), height: min(260, size.height))
        let ideal = actionWidth + toolbar.frame.width + 60
        if size.width < min(maxWidth, ideal) {
            setContentSize(NSSize(width: min(maxWidth, ideal), height: size.height))
            setFrameOrigin(NSPoint(x: round(area.midX - frame.width / 2), y: round(area.midY - frame.height / 2)))
        }
        delegate = self
    }

    override func cancelOperation(_ sender: Any?) {
        guard !isWritingOrDragging, attachedSheet == nil else { return }
        canvas.session?.finish()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !isWritingOrDragging && attachedSheet == nil }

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
        viewMode.isHidden = art.rect == sourceBounds
        if viewMode.isHidden { viewMode.selectedSegment = 0 }
        updateCopyButton()
        updateDimensions()
        layoutCanvas()
    }

    func updateCopyButton() {
        guard let session = canvas.session, let art = session.art else { return }
        let matches = session.field == nil && copied?.matches(art) == true
        let pending = matches && copied?.outcome == nil
        let current: Bool
        if matches, case .copied(let count) = copied?.outcome {
            current = count == session.clipboard.changeCount
        } else {
            current = false
        }
        let title = pending ? L("Copying…") : current ? L("Copied") : L("Copy")
        let symbol = pending ? "clock" : current ? "checkmark.circle.fill" : "doc.on.doc"
        copyButton.title = title
        copyButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        copyButton.contentTintColor = current ? .systemGreen : .labelColor
        copyButton.isEnabled = !pending
        copyButton.isBordered = !current
        copyButton.setAccessibilityLabel(current ? L("Copy again") : title)
    }

    func updateDimensions() {
        guard let session = canvas.session, let art = session.art else { return }
        let density = session.single?.scale ?? art.scale(on: session.screens)
        let size = CGSize(width: (art.rect.width * density).rounded(), height: (art.rect.height * density).rounded())
        guard pixelSize != size else { return }
        pixelSize = size
        subtitle = L10n.leftToRight("\(Int(size.width)) × \(Int(size.height))")
    }

    func resetCrop() {
        guard let session = canvas.session, var art = session.art, art.rect != sourceBounds else { return }
        art.rect = sourceBounds
        art.selection = nil
        session.change(art)
    }

    private var actionWidth: CGFloat {
        copyWidth + dragButton.frame.width + cancelButton.frame.width + saveButton.frame.width + 10
    }

    @objc private func layoutCanvas() {
        guard let body = contentView, let session = canvas.session, let art = session.art else { return }
        let area = body.bounds
        let bar = session.bar
        let stacked = area.width < actionWidth + bar.frame.width + 52
        let footer: CGFloat = stacked ? 108 : 64
        divider.frame = NSRect(x: 0, y: footer, width: area.width, height: 1)
        func place(_ button: NSButton, _ x: CGFloat, _ w: CGFloat) {
            button.frame = UILayout.frame(NSRect(x: x, y: 16, width: w, height: 32), in: area.width)
        }
        let saveX = area.width - 14 - saveButton.frame.width
        let cancelX = saveX - 6 - cancelButton.frame.width
        place(copyButton, 14, copyWidth)
        place(dragButton, 18 + copyWidth, dragButton.frame.width)
        place(saveButton, saveX, saveButton.frame.width)
        place(cancelButton, cancelX, cancelButton.frame.width)
        let center = stacked ? area.midX : (18 + copyWidth + dragButton.frame.width + cancelX) / 2
        let barFrame = NSRect(x: round(center - bar.frame.width / 2), y: stacked ? 59 : 12,
                              width: bar.frame.width, height: bar.frame.height)
        bar.frame = UILayout.frame(barFrame, in: area.width)

        let region = viewMode.selectedSegment == 1 ? sourceBounds : art.rect
        let zoom = min(2, (area.width - 72) / region.width, (area.height - footer - 72) / region.height)
        guard zoom > 0 else { return }
        canvasUnit = 1 / zoom
        let pad = 24 * canvasUnit
        let viewport = region.insetBy(dx: -pad, dy: -pad)
        let width = viewport.width * zoom
        let height = viewport.height * zoom
        let frame = CGRect(
            x: round(area.midX - width / 2), y: round(area.midY + footer / 2 - height / 2),
            width: width, height: height)
        guard canvas.viewport != viewport || canvas.frame != frame else { return }
        layoutBackdrop(frame: frame, viewport: viewport, zoom: zoom)
        canvas.viewport = viewport
        canvas.frame = frame
        canvas.bounds = CGRect(origin: .zero, size: viewport.size)
        canvas.needsDisplay = true
    }

    private func layoutBackdrop(frame: CGRect, viewport: CGRect, zoom: CGFloat) {
        let visible = sourceBounds.intersection(viewport)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = NSRect(
            x: frame.minX + (visible.minX - viewport.minX) * zoom,
            y: frame.minY + (viewport.maxY - visible.maxY) * zoom,
            width: visible.width * zoom, height: visible.height * zoom)
        for (display, image) in zip(layers, images) {
            image.frame = NSRect(
                x: (display.rect.minX - visible.minX) * zoom, y: (visible.maxY - display.rect.maxY) * zoom,
                width: display.rect.width * zoom, height: display.rect.height * zoom)
        }
        CATransaction.commit()
    }
}
