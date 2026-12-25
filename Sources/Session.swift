import AppKit
import UniformTypeIdentifiers

@MainActor final class Session: NSObject {
    let screens: [Display]
    let desktop: CGRect
    let height: CGFloat
    let targets = WindowTarget.visible()
    var panels: [Overlay] = []
    var single: Display?
    var limit: CGRect { single?.rect.intersection(desktop) ?? desktop }
    var pointer = CGPoint.zero
    var hover: CGRect?
    var art: Artwork?
    var past: [Artwork] = []
    var future: [Artwork] = []
    var draft: Mark?
    var tool = Tool.select
    var color = NSColor.systemRed
    var width: CGFloat = 3
    var fontSize: CGFloat = 24
    var field: NSTextField?
    var typing: Mark?
    var loading = false
    var finished = false
    lazy var bar = Toolbar(self)
    private var monitor: Any?
    private var anchor: CGPoint?
    private var original: Artwork?
    private var handle: Int?
    private var moving = false
    private var drawingRect = false
    private var previous = NSWorkspace.shared.frontmostApplication

    init(_ screens: [Display]) {
        self.screens = screens
        desktop = screens.reduce(CGRect.null) { $0.union($1.rect) }
        height = NSScreen.screens.first?.frame.height ?? 0
        super.init()
    }

    func show() {
        for display in screens {
            let panel = Overlay(display: display, session: self)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        updatePointer()
        NSApp.activate()
        currentPanel?.makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.modalWindow == nil, self.panels.contains(where: { $0.isKeyWindow }) else {
                return event
            }
            return self.key(event) ? nil : event
        }
    }

    var currentPanel: Overlay? { panels.first { $0.canvas.display.rect.contains(pointer) } ?? panels.first }

    func finish() {
        guard !finished else { return }
        finished = true
        if field != nil { commitText(cancel: true) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        App.shared.session = nil
        if NSApp.isActive { previous?.activate() }
    }

    func updatePointer() {
        let p = NSEvent.mouseLocation
        pointer = CGPoint(x: round(p.x), y: round(height - p.y))
        if art == nil && anchor == nil {
            let rect = targets.first { $0.rect.contains(pointer) }?.rect
            if hover != rect {
                hover = rect
                redraw()
            }
        }
    }

    func redraw() { for panel in panels { panel.canvas.needsDisplay = true } }

    func refresh() {
        redraw()
        guard let art, anchor == nil, !loading else {
            bar.removeFromSuperview()
            return
        }
        let panel = panels.max { a, b in
            func area(_ panel: Overlay) -> CGFloat {
                let r = panel.canvas.display.rect.intersection(art.rect)
                return r.isNull ? 0 : r.width * r.height
            }
            return area(a) < area(b)
        }
        guard let view = panel?.canvas else { return }
        let screen = view.display.rect
        let r = art.rect.intersection(screen).offsetBy(dx: -screen.minX, dy: -screen.minY)
        let w = bar.frame.width
        let h = bar.frame.height
        let x = max(6, min(view.bounds.width - w - 6, r.maxX - w))
        let y =
            r.maxY + h + 12 < view.bounds.height
            ? r.maxY + 9
            : (r.minY > h + 12 ? r.minY - h - 9 : min(view.bounds.height - h - 8, max(6, r.maxY - h - 10)))
        bar.setFrameOrigin(CGPoint(x: x, y: y))
        bar.update()
        if bar.superview !== view {
            bar.removeFromSuperview()
            view.addSubview(bar)
        }
    }

    func change(_ new: Artwork) {
        if let art { past.append(art) }
        future.removeAll()
        art = new
        refresh()
    }

    func undo() {
        commitText()
        guard let old = past.popLast(), let art else { return }
        future.append(art)
        self.art = old
        refresh()
    }

    func redo() {
        guard let next = future.popLast(), let art else { return }
        past.append(art)
        self.art = next
        refresh()
    }

    func clear() {
        commitText()
        if let art, !art.marks.isEmpty { change(Artwork(rect: art.rect)) }
    }

    func pick(_ tool: Tool) {
        commitText()
        self.tool = tool
        refresh()
    }

    func select(_ rect: CGRect) {
        commitText()
        single = nil
        art = Artwork(rect: rect)
        past.removeAll()
        future.removeAll()
        hover = nil
        tool = .select
        refresh()
    }

    func selectWindow(at p: CGPoint) {
        guard let target = targets.first(where: { $0.rect.contains(p) }) else {
            if let screen = currentPanel?.canvas.display { select(screen.rect) }
            return
        }
        let rect = target.rect.intersection(desktop)
        let scale = Artwork(rect: rect).scale(on: screens)
        loading = true
        select(rect)
        Task {
            let image = try? await target.snapshot(scale: scale)
            guard !finished else { return }
            single = image
            loading = false
            refresh()
        }
    }

    func hitHandle(_ p: CGPoint) -> Int? {
        art?.rect.handles.enumerated().first(where: { i, q in i != 4 && abs(q.x - p.x) <= 6 && abs(q.y - p.y) <= 6
        })?.offset
    }

    func down() {
        guard !loading else { return }
        commitText()
        updatePointer()
        let p = pointer
        original = art
        handle = hitHandle(p)
        moving = false
        drawingRect = false
        if handle == nil {
            if let art, art.rect.contains(p) {
                if tool == .select {
                    moving = true
                } else {
                    let mark = Mark(tool: tool, color: color, width: width, fontSize: fontSize, points: [p])
                    if tool == .text {
                        startText(mark)
                        return
                    }
                    draft = mark
                }
            } else {
                guard limit.contains(p) else { return }
                drawingRect = true
            }
        }
        anchor = p
        hover = nil
        bar.removeFromSuperview()
        redraw()
    }

    func drag() {
        guard let a = anchor else { return }
        updatePointer()
        let p = limit.clamp(pointer)
        if drawingRect {
            let rect = CGRect(from: a, to: p)
            art = Artwork(rect: rect, marks: original?.marks ?? [])
        } else if let handle, let original {
            art?.rect = original.rect.resized(at: handle, to: p)
        } else if moving, let r = original?.rect {
            let dx = max(limit.minX - r.minX, min(limit.maxX - r.maxX, p.x - a.x))
            let dy = max(limit.minY - r.minY, min(limit.maxY - r.maxY, p.y - a.y))
            art?.rect = r.offsetBy(dx: dx, dy: dy)
        } else if let rect = art?.rect {
            if tool == .pen { draft?.points.append(rect.clamp(p)) } else { draft?.points = [a, rect.clamp(p)] }
        }
        redraw()
    }

    func up() {
        guard let a = anchor else { return }
        drag()
        anchor = nil
        defer {
            original = nil
            draft = nil
            refresh()
        }
        if let draft, var next = art {
            next.marks.append(draft)
            change(next)
        } else if drawingRect && abs(pointer.x - a.x) < 3 && abs(pointer.y - a.y) < 3 {
            art = original
            if original == nil { selectWindow(at: a) }
        } else if let rect = art?.rect, rect.width >= 2, rect.height >= 2,
            screens.contains(where: { $0.rect.intersects(rect) })
        {
            if let original, original.rect != rect {
                past.append(original)
                future.removeAll()
            }
        } else {
            art = original
        }
    }

    func startText(_ mark: Mark) {
        guard let canvas = currentPanel?.canvas, let p = mark.points.first, let rect = art?.rect else { return }
        let field = NSTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = color
        field.focusRingType = .none
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.frame = CGRect(
            x: p.x - canvas.display.rect.minX - 2, y: p.y - canvas.display.rect.minY,
            width: max(28, min(rect.maxX, canvas.display.rect.maxX) - p.x + 2), height: ceil(fontSize * 1.4))
        self.field = field
        typing = mark
        canvas.addSubview(field)
        canvas.window?.makeKeyAndOrderFront(nil)
        canvas.window?.makeFirstResponder(field)
    }

    func commitText(cancel: Bool = false) {
        guard let field, var mark = typing else { return }
        mark.text = field.stringValue
        self.field = nil
        typing = nil
        field.removeFromSuperview()
        if !cancel, !mark.text.isEmpty, var next = art {
            next.marks.append(mark)
            change(next)
        }
    }

    func key(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let cmd = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        if let field {
            if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
            if event.keyCode == 53 {
                commitText(cancel: true)
                return true
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                commitText()
                return true
            }
            if cmd, let editor = field.currentEditor() as? NSTextView {
                switch key {
                case "c": editor.copy(nil)
                case "v": editor.paste(nil)
                case "x": editor.cut(nil)
                case "a": editor.selectAll(nil)
                case "z": if shift { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
                default: return false
                }
                return true
            }
            return false
        }
        if event.keyCode == 53 {
            finish()
            return true
        }
        guard !loading, anchor == nil else { return true }
        if cmd {
            switch key {
            case "a":
                updatePointer()
                select(shift ? desktop : currentPanel?.canvas.display.rect ?? desktop)
            case "c": output(save: false)
            case "s": output(save: true)
            case "z": if shift { redo() } else { undo() }
            case "y": redo()
            case ",": App.shared.showPreferences()
            case "w": finish()
            case "q": NSApp.terminate(nil)
            default: return false
            }
        } else if key == " " && art == nil {
            updatePointer()
            selectWindow(at: pointer)
        } else if art != nil {
            switch key {
            case "v": pick(.select)
            case "r": pick(.box)
            case "a": pick(.arrow)
            case "p": pick(.pen)
            case "t": pick(.text)
            case "\r", "\u{3}": output(save: false)
            case "\u{7f}": clear()
            default: return false
            }
        }
        return true
    }

    func output(save: Bool) {
        commitText()
        guard let art else { return }
        var url: URL?
        if save {
            let dialog = NSSavePanel()
            dialog.allowedContentTypes = [.png]
            dialog.nameFieldStringValue =
                "Kiri " + Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + ".png"
            for panel in panels { panel.orderOut(nil) }
            let result = dialog.runModal()
            for panel in panels { panel.orderFrontRegardless() }
            currentPanel?.makeKeyAndOrderFront(nil)
            guard result == .OK, let target = dialog.url else { return }
            url = target
        }
        do {
            guard let image = art.render(screens, window: single),
                let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            if let url {
                try png.write(to: url, options: .atomic)
            } else {
                let board = NSPasteboard.general
                board.clearContents()
                guard board.setData(png, forType: .png) else { throw CocoaError(.fileWriteUnknown) }
            }
            finish()
        } catch {
            let alert = NSAlert(error: error)
            alert.window.level = .screenSaver
            alert.runModal()
        }
    }
}
