import AppKit

@MainActor final class Overlay: NSPanel {
    let canvas: Canvas
    override var canBecomeKey: Bool { true }
    init(display: Display, session: Session) {
        canvas = Canvas(display, session)
        super.init(
            contentRect: canvas.viewport.flip(session.height), styleMask: .borderless, backing: .buffered,
            defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        isReleasedWhenClosed = false
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        contentView = canvas
        setFrame(canvas.viewport.flip(session.height), display: true)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor final class Canvas: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    private var preview: DragPreview?
    let display: Display
    let viewport: CGRect
    weak var session: Session?
    init(_ display: Display, _ session: Session) {
        self.display = display
        viewport = session.viewport ?? display.rect
        self.session = session
        super.init(frame: CGRect(origin: .zero, size: viewport.size))
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func showPreview(_ action: Gesture.Action, in session: Session) -> Bool {
        guard let layer, let art = session.art else { return false }
        let framing: Bool
        switch action {
        case .frame, .pan, .resize:
            guard art.marks.isEmpty else { return false }
            framing = true
        case .draw:
            guard let draft = session.draft, draft.points.count > 1 else { return false }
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
        preview?.remove()
        preview = nil
        needsDisplay = true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        guard let session else { return }
        session.updatePointer()
        if let bar = toolbarFrame, bar.contains(session.pointer) {
            NSCursor.arrow.set()
            return
        }
        if let control = session.control(at: session.pointer) {
            switch control {
            case .port: NSCursor.crosshair.set()
            case .corner, .endpoint, .bend: NSCursor.openHand.set()
            }
        } else if let i = session.hitHandle(session.pointer) {
            if i == 1 || i == 7 {
                NSCursor.resizeUpDown.set()
            } else if i == 3 || i == 5 {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else if session.art?.rect.contains(session.pointer) == true {
            switch session.tool {
            case .select:
                if session.art?.hit(session.pointer) != nil {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            case .text: NSCursor.iBeam.set()
            default: NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }
    private func location(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: round(viewport.minX + point.x), y: round(viewport.minY + point.y))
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
    override func rightMouseDown(with event: NSEvent) { session?.finish() }

    override func draw(_ dirtyRect: NSRect) {
        guard let session, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let screen = viewport
        ctx.translateBy(x: -screen.minX, y: -screen.minY)
        if session.sourceURL != nil {
            NSColor.windowBackgroundColor.setFill()
            screen.fill()
            display.draw(operation: .sourceOver)
        } else {
            display.draw()
        }
        if let single = session.single {
            NSColor(white: 0.13, alpha: 1).setFill()
            single.rect.fill()
            single.draw()
        }
        if preview?.framing == true { return }
        let r = session.art?.rect ?? session.hover
        let tint = NSBezierPath(rect: screen)
        tint.windingRule = .evenOdd
        if let r { tint.appendRect(r) }
        NSColor.black.withAlphaComponent(0.43).setFill()
        tint.fill()
        let blue = NSColor.controlAccentColor
        if let r, !r.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            r.clip()
            if let art = session.art {
                for var mark in art.marks {
                    if mark.id == session.typing?.id {
                        if mark.tool != .arrow { continue }
                        mark.text = ""
                    }
                    mark.draw(highlighted: mark.id == art.selection && session.draft == nil)
                }
                if preview == nil { session.draft?.draw() }
                if session.typing == nil {
                    if let selected = art.selected, session.draft == nil {
                        drawSelection(selected)
                    }
                    if session.draft?.tool == .arrow || session.changingEndpoint {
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
            blue.setStroke()
            let edge = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
            edge.lineWidth = 1.5
            edge.stroke()
            if let art = session.art {
                for (i, p) in r.handles.enumerated() where i != 4 {
                    let handle = NSBezierPath(
                        roundedRect: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8), xRadius: 2, yRadius: 2)
                    NSColor.white.setFill()
                    handle.fill()
                    handle.stroke()
                }
                let scale = art.scale(on: session.screens)
                if r.intersects(screen) {
                    badge(
                        "\(Int((r.width*scale).rounded())) × \(Int((r.height*scale).rounded()))",
                        at: CGPoint(x: max(screen.minX + 10, r.minX), y: max(screen.minY + 10, r.minY - 32)))
                }
            }
        }
        if session.art == nil {
            badge(
                "Drag to select    Click a window    ⌘A This display    ⇧⌘A All displays",
                at: CGPoint(x: screen.midX, y: screen.maxY - 84), centered: true)
        } else if session.loading {
            badge("Capturing window…", at: CGPoint(x: screen.midX, y: screen.midY), centered: true)
        }
    }

    private func dot(_ p: CGPoint, active: Bool = false) {
        let radius: CGFloat = active ? 6 : 4.5
        let circle = NSBezierPath(
            ovalIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
        NSColor.controlAccentColor.setFill()
        NSColor.white.setStroke()
        circle.lineWidth = 1.5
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

    private func drawSelection(_ mark: Mark) {
        if mark.tool == .arrow {
            if let p = mark.bendControl {
                let diamond = NSBezierPath()
                diamond.move(to: CGPoint(x: p.x, y: p.y - 6))
                diamond.line(to: CGPoint(x: p.x + 6, y: p.y))
                diamond.line(to: CGPoint(x: p.x, y: p.y + 6))
                diamond.line(to: CGPoint(x: p.x - 6, y: p.y))
                diamond.close()
                NSColor.white.setFill()
                diamond.fill()
                NSColor.controlAccentColor.setStroke()
                diamond.lineWidth = 2
                diamond.stroke()
            }
            for p in mark.points { dot(p) }
            return
        }
        let rect = mark.outerBounds.insetBy(dx: -4, dy: -4)
        let frame = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        NSColor.white.withAlphaComponent(0.75).setStroke()
        frame.lineWidth = 2
        frame.stroke()
        NSColor.controlAccentColor.setStroke()
        frame.lineWidth = 1.25
        frame.setLineDash([4, 3], count: 2, phase: 0)
        frame.stroke()
        if mark.tool == .box {
            let handles = rect.handles
            for i in [0, 2, 6, 8] {
                let p = handles[i]
                let square = NSBezierPath(
                    roundedRect: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7), xRadius: 1.5,
                    yRadius: 1.5)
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
