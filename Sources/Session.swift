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
    var border: NSColor?
    var borderWidth: CGFloat = 2
    var arrowStyle: ArrowStyle = .straight
    var showsTip = true
    var field: NSTextField?
    var typing: Mark?
    var loading = false
    var finished = false
    lazy var bar = Toolbar(self)
    private var monitor: Any?
    var gesture: Gesture?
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
        if art == nil && gesture == nil {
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
        guard let art, gesture == nil, !loading else {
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
        bar.update()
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
        tool = .select
        self.art = old
        refresh()
    }

    func redo() {
        guard let next = future.popLast(), let art else { return }
        past.append(art)
        tool = .select
        self.art = next
        refresh()
    }

    func clear() {
        commitText()
        if let art, !art.marks.isEmpty { change(Artwork(rect: art.rect)) }
    }

    func pick(_ tool: Tool, withTip: Bool = true) {
        commitText()
        art?.selection = nil
        self.tool = tool
        if tool == .arrow { showsTip = withTip }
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
        guard let index = targets.firstIndex(where: { $0.rect.contains(p) }) else {
            if let screen = currentPanel?.canvas.display { select(screen.rect) }
            return
        }
        let target = targets[index]
        let rect = target.rect.intersection(desktop)
        // A visible window is already in the frozen frame. Recapturing after activation can lose transient UI.
        guard targets[..<index].contains(where: { $0.rect.intersects(rect) }) else {
            select(rect)
            return
        }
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

    func put(_ mark: Mark) {
        guard var next = art else { return }
        tool = .select
        if next.selected == mark {
            refresh()
            return
        }
        next.replace(mark)
        change(next)
    }

    func deleteSelection() {
        guard var next = art, next.selection != nil else { return }
        next.deleteSelection()
        change(next)
    }

    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let art, var mark = art.selected else { return }
        mark.move(dx: dx, dy: dy, within: art.rect)
        put(mark)
    }

    func startText(_ mark: Mark) {
        guard let first = mark.points.first, let rect = art?.rect else { return }
        let line = mark.tool == .arrow
        let label = mark.labelRect
        let p: CGPoint
        if !label.isNull {
            p = CGPoint(x: label.midX, y: label.midY)
        } else if line {
            p = LineRoute(mark).point(at: mark.labelFraction)
        } else {
            p = first
        }
        guard
            let canvas = panels.first(where: { $0.canvas.display.rect.contains(p) })?.canvas
                ?? currentPanel?.canvas
        else { return }
        let field = NSTextField(string: mark.text)
        field.setAccessibilityIdentifier(line ? "kiri.edit.label" : "kiri.edit.text")
        field.setAccessibilityLabel(line ? "Line Label" : "Annotation Text")
        field.isBordered = false
        field.drawsBackground = false
        field.font = mark.font
        field.textColor = mark.color
        field.focusRingType = .none
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.frame = CGRect(
            x: p.x - canvas.display.rect.minX - 2, y: p.y - canvas.display.rect.minY,
            width: max(28, min(rect.maxX, canvas.display.rect.maxX) - p.x + 2), height: ceil(mark.fontSize * 1.4))
        if line {
            let visible = rect.intersection(canvas.display.rect)
            let width = min(visible.width, max(140, label.width + 30))
            let height = ceil(mark.fontSize * 1.4) + 6
            field.frame = CGRect(
                x: max(visible.minX, min(visible.maxX - width, p.x - width / 2)) - canvas.display.rect.minX,
                y: max(visible.minY, min(visible.maxY - height, p.y - height / 2)) - canvas.display.rect.minY,
                width: width, height: height)
            field.isBezeled = true
            field.bezelStyle = .roundedBezel
            field.drawsBackground = true
            field.alignment = .center
            field.textColor = .textColor
            field.focusRingType = .default
        }
        self.field = field
        typing = mark
        canvas.addSubview(field)
        if canvas.window?.isVisible == true { canvas.window?.makeKey() }
        canvas.window?.makeFirstResponder(field)
        refresh()
    }

    func commitText(cancel: Bool = false) {
        guard let field, var mark = typing else { return }
        mark.text = field.currentEditor()?.string ?? field.stringValue
        self.field = nil
        typing = nil
        field.removeFromSuperview()
        tool = .select
        if !cancel, mark.tool == .arrow {
            if mark.text.isEmpty { mark.labelFraction = 0.5 }
            put(mark)
        } else if !cancel, !mark.text.isEmpty {
            put(mark)
        } else if !cancel, mark.id == art?.selection {
            deleteSelection()
        } else if !finished {
            refresh()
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
            if let gesture {
                art = gesture.original
                self.gesture = nil
                draft = nil
                refresh()
            } else if art?.selection != nil || tool != .select {
                pick(.select)
            } else {
                finish()
            }
            return true
        }
        guard !loading, gesture == nil else { return true }
        if !cmd, art?.selection != nil {
            let step: CGFloat = shift ? 10 : 1
            switch event.keyCode {
            case 123:
                nudge(-step, 0)
                return true
            case 124:
                nudge(step, 0)
                return true
            case 125:
                nudge(0, step)
                return true
            case 126:
                nudge(0, -step)
                return true
            default: break
            }
        }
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
            case "l": pick(.arrow, withTip: false)
            case "p": pick(.pen)
            case "t": pick(.text)
            case "\r", "\u{3}": output(save: false)
            case "\u{7f}", "\u{f728}": if shift { clear() } else { deleteSelection() }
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
