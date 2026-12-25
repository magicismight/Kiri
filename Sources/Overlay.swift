import AppKit

@MainActor final class Overlay: NSPanel {
    let canvas: Canvas
    override var canBecomeKey: Bool { true }
    init(display: Display, session: Session) {
        canvas = Canvas(display, session)
        super.init(
            contentRect: display.rect.flip(session.height), styleMask: .borderless, backing: .buffered,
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
        setFrame(display.rect.flip(session.height), display: true)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor final class Canvas: NSView {
    override var isFlipped: Bool { true }
    let display: Display
    weak var session: Session?
    init(_ display: Display, _ session: Session) {
        self.display = display
        self.session = session
        super.init(frame: CGRect(origin: .zero, size: display.rect.size))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        guard let session else { return }
        session.updatePointer()
        if let i = session.hitHandle(session.pointer) {
            if i == 1 || i == 7 {
                NSCursor.resizeUpDown.set()
            } else if i == 3 || i == 5 {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else if session.art?.rect.contains(session.pointer) == true {
            switch session.tool {
            case .select: NSCursor.openHand.set()
            case .text: NSCursor.iBeam.set()
            default: NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        session?.down()
    }
    override func mouseDragged(with event: NSEvent) { session?.drag() }
    override func mouseUp(with event: NSEvent) { session?.up() }
    override func rightMouseDown(with event: NSEvent) { session?.finish() }

    override func draw(_ dirtyRect: NSRect) {
        guard let session, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let screen = display.rect
        ctx.translateBy(x: -screen.minX, y: -screen.minY)
        display.draw()
        if let single = session.single {
            NSColor(white: 0.13, alpha: 1).setFill()
            single.rect.fill()
            single.draw()
        }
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
            for mark in session.art?.marks ?? [] { mark.draw() }
            session.draft?.draw()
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
                        "\(Int(r.width*scale)) × \(Int(r.height*scale))",
                        at: CGPoint(x: max(screen.minX + 10, r.minX), y: max(screen.minY + 10, r.minY - 32)))
                }
            }
        }
        if session.art == nil {
            badge(
                "拖动框选    单击窗口    ⌘A 本屏    ⇧⌘A 全部屏幕",
                at: CGPoint(x: screen.midX, y: screen.maxY - 84), centered: true)
        } else if session.loading {
            badge("正在截取窗口…", at: CGPoint(x: screen.midX, y: screen.midY), centered: true)
        }
    }

    func badge(_ text: String, at point: CGPoint, centered: Bool = false) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white, .font: font]
        let size = (text as NSString).size(withAttributes: attrs)
        let w = ceil(size.width) + 22
        let x = min(point.x - (centered ? w / 2 : 0), display.rect.maxX - w - 6)
        let frame = CGRect(x: floor(x), y: point.y, width: w, height: ceil(size.height) + 10)
        NSColor(white: 0.09, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8).fill()
        (text as NSString).draw(at: CGPoint(x: frame.minX + 11, y: frame.minY + 5), withAttributes: attrs)
    }
}
