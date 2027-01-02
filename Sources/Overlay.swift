import AppKit

@MainActor class CanvasPanel: NSPanel {
    let canvas: Canvas
    override var canBecomeKey: Bool { true }
    init(canvas: Canvas, rect: CGRect, style: NSWindow.StyleMask) {
        self.canvas = canvas
        super.init(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
    }
}

@MainActor final class Overlay: CanvasPanel {
    init(display: Display, session: Session) {
        let canvas = Canvas(display, session)
        super.init(canvas: canvas, rect: canvas.viewport.flip(session.height), style: .borderless)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // A separate layer avoids repainting millions of frozen pixels on each hover.
        if session.sourceURL == nil, let body = contentView {
            body.wantsLayer = true
            let background = CALayer()
            background.frame = body.bounds
            background.contents = display.image
            background.contentsScale = display.scale
            background.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            body.layer?.addSublayer(background)
            canvas.autoresizingMask = [.width, .height]
            body.addSubview(canvas)
        } else {
            contentView = canvas
        }
        setFrame(canvas.viewport.flip(session.height), display: true)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor final class Canvas: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { session?.editor == nil && session?.sourceURL != nil }
    private var preview: DragPreview?
    private var maskRenderer: MaskRenderer?
    private var brushCursor: NSCursor?
    let display: Display
    var viewport: CGRect
    weak var session: Session?
    init(_ display: Display, _ session: Session) {
        self.display = display
        viewport = session.viewport ?? display.rect
        self.session = session
        super.init(frame: CGRect(origin: .zero, size: viewport.size))
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool {
        guard let session, session.sourceURL == nil, session.editor == nil, session.single == nil,
            !session.loading else {
            return false
        }
        guard let art = session.art else { return true }
        if art.marks.isEmpty && session.draft == nil { return true }
        return !art.rect.insetBy(dx: -8, dy: -8).intersects(viewport)
    }
    override func updateLayer() {
        guard let session, let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.contents = nil
        if preview == nil { preview = DragPreview(layer: layer, screen: viewport, framing: true) }
        if let art = session.art {
            let toolbar = toolbarFrame?.offsetBy(dx: -viewport.minX, dy: -viewport.minY)
            preview?.select(
                art.rect, scale: art.scale(on: session.screens), settled: session.gesture?.isDragging != true,
                toolbar: toolbar)
        } else {
            preview?.hover(session.hover)
        }
    }

    func updateCrop(from old: CGRect?, to rect: CGRect, action: Gesture.Action, in session: Session) {
        if session.editor != nil { return refresh() }
        let visible = viewport.insetBy(dx: -8, dy: -8)
        if let old, !visible.intersects(old), !visible.intersects(rect) { return }
        if wantsUpdateLayer {
            needsDisplay = true
        } else if !showPreview(action, in: session) {
            refresh()
        }
    }

    func showPreview(_ action: Gesture.Action, in session: Session) -> Bool {
        guard let layer, let art = session.art else { return false }
        let framing: Bool
        switch action {
        case .frame, .pan, .resize:
            guard art.marks.isEmpty else { return false }
            framing = true
        case .draw:
            guard let draft = session.draft, draft.points.count > 1, !draft.tool.isMask else { return false }
            if wantsUpdateLayer { return true }
            framing = false
        default: return false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if preview == nil {
            preview = DragPreview(layer: layer, screen: viewport, framing: framing)
            needsDisplay = true
        }
        if framing {
            preview?.select(art.rect, scale: art.scale(on: session.screens))
        } else if let draft = session.draft {
            if preview?.stroke(draft, in: session) == true { needsDisplay = true }
        }
        return true
    }

    func refresh() {
        if !wantsUpdateLayer || preview?.framing == false {
            preview?.remove()
            preview = nil
        }
        needsDisplay = true
        if let session, let window, session.isPaintingMosaic || brushCursor != nil {
            let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(p) {
                updateCursor(at: CGPoint(x: p.x + viewport.minX, y: p.y + viewport.minY), in: session)
            }
            if !session.isPaintingMosaic { brushCursor = nil }
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        guard let session else { return }
        if session.editor != nil { session.pointer = location(event) } else { session.updatePointer() }
        updateCursor(at: session.pointer, in: session)
    }

    private func updateCursor(at point: CGPoint, in session: Session) {
        if let bar = toolbarFrame, bar.contains(point) {
            NSCursor.arrow.set()
            return
        }
        if let control = session.control(at: point) {
            switch control {
            case .port: NSCursor.crosshair.set()
            case .corner, .endpoint, .bend: NSCursor.openHand.set()
            }
        } else if let i = session.hitHandle(point) {
            if i == 1 || i == 7 {
                NSCursor.resizeUpDown.set()
            } else if i == 3 || i == 5 {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else if session.art?.rect.contains(point) == true {
            switch session.tool {
            case .select:
                if session.art?.hit(point) != nil {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            case .text: NSCursor.iBeam.set()
            case .mosaic where session.isPaintingMosaic:
                let diameter = max(2, (session.brushSize / (session.editor?.canvasUnit ?? 1)).rounded())
                if brushCursor?.image.size.width != diameter {
                    brushCursor = Self.makeBrushCursor(diameter)
                }
                brushCursor?.set()
            default: NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    private static func makeBrushCursor(_ diameter: CGFloat) -> NSCursor {
        let image = NSImage(size: CGSize(width: diameter, height: diameter), flipped: false) { rect in
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            NSColor.systemGray.setStroke()
            ring.lineWidth = 1
            ring.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: diameter / 2, y: diameter / 2))
    }
    private func location(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: viewport.minX + local.x, y: viewport.minY + local.y)
        if let editor = session?.editor {
            let origin = editor.sourceBounds.origin
            let scale = editor.layers.first { $0.rect.contains(point) }?.scale ?? display.scale
            return CGPoint(
                x: origin.x + round((point.x - origin.x) * scale) / scale,
                y: origin.y + round((point.y - origin.y) * scale) / scale)
        }
        return CGPoint(x: round(point.x), y: round(point.y))
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        session?.down(at: location(event), clicks: event.clickCount)
    }
    override func mouseDragged(with event: NSEvent) {
        session?.drag(to: location(event), shift: event.modifierFlags.contains(.shift))
    }
    override func mouseUp(with event: NSEvent) {
        session?.up(at: location(event), shift: event.modifierFlags.contains(.shift))
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let session, session.gesture == nil, !session.loading, session.editor?.writing != true else { return }
        if let menu = session.lineMenu(at: location(event)) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else if session.editor == nil {
            session.finish()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let session, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let screen = viewport
        ctx.translateBy(x: -screen.minX, y: -screen.minY)
        let editor = session.editor
        if editor == nil, session.sourceURL != nil {
            NSColor.windowBackgroundColor.setFill()
            screen.fill()
            display.draw(operation: .sourceOver)
        }
        if editor == nil, let single = session.single {
            NSColor(white: 0.13, alpha: 1).setFill()
            single.rect.fill()
            single.draw()
        }
        if preview?.framing == true { return }
        let r = session.art?.rect ?? session.hover
        let tint = NSBezierPath(rect: editor?.sourceBounds ?? screen)
        tint.windingRule = .evenOdd
        if let r { tint.appendRect(r) }
        NSColor.black.withAlphaComponent(editor == nil ? 0.43 : 0.56).setFill()
        tint.fill()
        let blue = NSColor.controlAccentColor
        if let r, !r.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            r.clip()
            if let art = session.art {
                let layers = editor?.layers ?? session.single.map { [$0] } ?? session.screens
                let masks = MaskRenderer(art, layers: layers, draft: session.draft, previous: maskRenderer)
                maskRenderer = masks
                for var mark in art.marks {
                    if mark.id == session.typing?.id {
                        if !mark.tool.isLine { continue }
                        mark.text = ""
                    }
                    let highlighted = art.selection == .all || art.selection == .mark(mark.id)
                    mark.draw(over: masks, highlighted: highlighted && session.draft == nil)
                }
                if preview == nil { session.draft?.draw(over: masks) }
                if session.typing == nil {
                    if session.draft == nil {
                        if art.selection == .all {
                            for mark in art.marks { drawSelection(mark, grouped: true) }
                        } else if let selected = art.selected {
                            drawSelection(selected)
                        }
                    }
                    if session.draft?.tool.isLine == true || session.changingEndpoint {
                        let arrow = session.draft ?? art.selected
                        for mark in art.marks where mark.acceptsConnections {
                            if mark.outerBounds.insetBy(dx: -16, dy: -16).contains(session.pointer)
                                || mark.id == arrow?.start?.id || mark.id == arrow?.end?.id
                            {
                                ports(mark, arrow: arrow)
                            }
                        }
                    }
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            let unit = editor?.canvasUnit ?? 1
            blue.setStroke()
            let edge = NSBezierPath(rect: r.insetBy(dx: -0.5 * unit, dy: -0.5 * unit))
            edge.lineWidth = 1.5 * unit
            edge.stroke()
            if let art = session.art {
                for (i, p) in r.handles.enumerated() where i != 4 {
                    let handle = NSBezierPath(
                        roundedRect: CGRect(x: p.x - 4 * unit, y: p.y - 4 * unit, width: 8 * unit, height: 8 * unit),
                        xRadius: 2 * unit, yRadius: 2 * unit)
                    handle.lineWidth = unit
                    NSColor.white.setFill()
                    handle.fill()
                    handle.stroke()
                }
                if editor == nil, r.intersects(screen) {
                    let scale = session.single?.scale ?? art.scale(on: session.screens)
                    badge(
                        L10n.leftToRight("\(Int((r.width * scale).rounded())) × \(Int((r.height * scale).rounded()))"),
                        at: CGPoint(x: max(screen.minX + 10, r.minX), y: max(screen.minY + 10, r.minY - 32)))
                }
            }
        }
        if session.loading {
            badge(L("Capturing window…"), at: CGPoint(x: screen.midX, y: screen.midY), centered: true)
        }
    }

    private func dot(_ p: CGPoint, active: Bool = false) {
        let unit = session?.editor?.canvasUnit ?? 1
        let radius: CGFloat = (active ? 6 : 4.5) * unit
        let circle = NSBezierPath(
            ovalIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
        NSColor.controlAccentColor.setFill()
        NSColor.white.setStroke()
        circle.lineWidth = 1.5 * unit
        circle.fill()
        circle.stroke()
    }

    private func ports(_ mark: Mark, arrow: Mark? = nil) {
        let rect = mark.outerBounds
        for side in Side.allCases {
            let link = Connection(id: mark.id, side: side)
            let active = arrow?.start == link || arrow?.end == link
            dot(side.point(on: rect, outset: arrow == nil ? 4 : 0), active: active)
        }
    }

    private func drawSelection(_ mark: Mark, grouped: Bool = false) {
        let unit = session?.editor?.canvasUnit ?? 1
        if mark.tool.isLine {
            guard !grouped else { return }
            if let p = mark.bendControl {
                let size = 6 * unit
                let diamond = NSBezierPath()
                diamond.move(to: CGPoint(x: p.x, y: p.y - size))
                diamond.line(to: CGPoint(x: p.x + size, y: p.y))
                diamond.line(to: CGPoint(x: p.x, y: p.y + size))
                diamond.line(to: CGPoint(x: p.x - size, y: p.y))
                diamond.close()
                NSColor.white.setFill()
                diamond.fill()
                NSColor.controlAccentColor.setStroke()
                diamond.lineWidth = 2 * unit
                diamond.stroke()
            }
            for p in mark.points { dot(p) }
            return
        }
        let rect = mark.outerBounds.insetBy(dx: -4, dy: -4)
        let frame = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        NSColor.white.withAlphaComponent(0.75).setStroke()
        frame.lineWidth = 2 * unit
        frame.stroke()
        NSColor.controlAccentColor.setStroke()
        frame.lineWidth = 1.25 * unit
        frame.setLineDash([4 * unit, 3 * unit], count: 2, phase: 0)
        frame.stroke()
        guard !grouped else { return }
        if mark.hasCorners {
            let handles = rect.handles
            for i in [0, 2, 6, 8] {
                let p = handles[i]
                let square = NSBezierPath(
                    roundedRect: CGRect(x: p.x - 3.5 * unit, y: p.y - 3.5 * unit, width: 7 * unit, height: 7 * unit),
                    xRadius: 1.5 * unit, yRadius: 1.5 * unit)
                square.lineWidth = unit
                NSColor.white.setFill()
                square.fill()
                square.stroke()
            }
        }
        if mark.acceptsConnections { ports(mark) }
    }

    private var toolbarFrame: CGRect? {
        guard let bar = subviews.first(where: { $0 is Toolbar && !$0.isHidden }) else { return nil }
        return bar.frame.offsetBy(dx: viewport.minX, dy: viewport.minY)
    }

    func badge(_ text: String, at point: CGPoint, centered: Bool = false) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white, .font: font]
        let size = (text as NSString).size(withAttributes: attrs)
        let w = ceil(size.width) + 22
        let x = min(point.x - (centered ? w / 2 : 0), viewport.maxX - w - 6)
        var frame = CGRect(x: floor(x), y: point.y, width: w, height: ceil(size.height) + 10)
        if !centered, let bar = toolbarFrame, frame.intersects(bar.insetBy(dx: -6, dy: -6)) {
            let above = bar.minY - frame.height - 8
            frame.origin.y = above >= viewport.minY + 6 ? above : bar.maxY + 22
        }
        NSColor(white: 0.09, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8).fill()
        (text as NSString).draw(at: CGPoint(x: frame.minX + 11, y: frame.minY + 5), withAttributes: attrs)
    }
}
