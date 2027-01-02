import AppKit
import UniformTypeIdentifiers

@MainActor final class Session: NSObject {
    let screens: [Display]
    let desktop: CGRect
    let height: CGFloat
    let targets: [WindowTarget]
    let sourceURL: URL?
    let viewport: CGRect?
    var panels: [CanvasPanel] = []
    var editor: SnapshotEditor? { panels.first as? SnapshotEditor }
    var single: Display? {
        didSet {
            preparedPreview = nil
            preparedEditor = nil
        }
    }
    var preparedPreview: PreviewCopy?
    var previewPreparation: Task<Void, Never>?
    var preparedEditor: SnapshotEditor?
    private(set) var windowBounds: CGRect?
    var limit: CGRect { editor?.sourceBounds ?? single?.rect.intersection(desktop) ?? desktop }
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
    var blockSize = Mosaic.defaultSize
    var mosaicMode = Mosaic.Mode.brush
    var brushSize = Mosaic.defaultBrushSize
    var isPaintingMosaic: Bool { tool == .mosaic && mosaicMode == .brush }
    // A double-click must not export a dot or interrupt text entry.
    var drawsOnClick: Bool { tool == .pen || tool == .text || isPaintingMosaic }
    var border: NSColor?
    var borderWidth: CGFloat = 2
    var arrowStyle: ArrowStyle = .straight
    var arrowheads: Arrowheads = .end
    var pattern: LinePattern = .solid
    var field: NSTextField?
    var typing: Mark?
    var loading = false
    var finished = false
    lazy var bar = Toolbar(self)
    lazy var clipboard = NSPasteboard.general
    private var monitor: Any?
    var gesture: Gesture?
    private var previous = NSWorkspace.shared.frontmostApplication

    init(_ screens: [Display], targets: [WindowTarget] = [], sourceURL: URL? = nil, viewport: CGRect? = nil) {
        self.sourceURL = sourceURL
        self.viewport = viewport
        self.targets = targets
        self.screens = screens
        desktop = screens.reduce(CGRect.null) { $0.union($1.rect) }
        height = NSScreen.screens.first?.frame.height ?? 0
        super.init()
    }

    convenience init(file: URL, viewport: CGRect) throws {
        let input = try AgentCLI.readPNG(file)
        let scale = max(
            1, input.rect.width / max(1, viewport.width - 72),
            input.rect.height / max(1, viewport.height - 176))
        let width = input.rect.width / scale
        let height = input.rect.height / scale
        let frame = CGRect(
            x: floor(viewport.midX - width / 2), y: floor(viewport.midY - height / 2),
            width: width, height: height)
        self.init([Display(rect: frame, scale: scale, image: input.image)], sourceURL: file, viewport: viewport)
        art = Artwork(rect: frame)
    }

    func show(on screen: NSScreen? = nil, timing: CaptureTiming? = nil) {
        if sourceURL != nil {
            NSApp.activate()
            editSnapshot(on: screen ?? NSScreen.main)
        } else {
            updatePointer()
            var ordered = screens
            if let index = ordered.firstIndex(where: { $0.rect.contains(pointer) }) {
                ordered.swapAt(0, index)
            }
            for display in ordered {
                let panel = Overlay(display: display, session: self)
                panels.append(panel)
                panel.orderFrontRegardless()
                if panels.count == 1 { timing?.mark("first window ordered") }
            }
            NSApp.activate()
            currentPanel?.makeKeyAndOrderFront(nil)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.modalWindow == nil, self.panels.contains(where: { $0.isKeyWindow }) else {
                return event
            }
            return self.key(event) ? nil : event
        }
    }

    var currentPanel: CanvasPanel? { panels.first { $0.canvas.viewport.contains(pointer) } ?? panels.first }

    func finish() {
        guard !finished else { return }
        finished = true
        preparedPreview = nil
        preparedEditor = nil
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

    func redraw() { for panel in panels { panel.canvas.refresh() } }

    func refresh() {
        redraw()
        if let editor {
            editor.refresh()
            return
        }
        guard let art, gesture == nil, !loading else {
            bar.isHidden = true
            return
        }
        let panel = panels.max { a, b in
            @MainActor func area(_ panel: CanvasPanel) -> CGFloat {
                let r = panel.canvas.viewport.intersection(art.rect)
                return r.isNull ? 0 : r.width * r.height
            }
            return area(a) < area(b)
        }
        guard let view = panel?.canvas else { return }
        prepareSettledPreview()
        bar.isHidden = false
        bar.update()
        let screen = view.viewport
        let r = art.rect.intersection(screen).offsetBy(dx: -screen.minX, dy: -screen.minY)
        let w = bar.frame.width
        let h = bar.frame.height
        let gap: CGFloat = 14
        let inset: CGFloat = 10
        let x = max(inset, min(view.bounds.width - w - inset, round(r.midX - w / 2)))
        let y: CGFloat
        if r.maxY + gap + h + inset <= view.bounds.height {
            y = r.maxY + gap
        } else if r.minY >= inset + h + gap {
            y = r.minY - gap - h
        } else {
            y = min(view.bounds.height - h - inset, max(inset, r.maxY - h - gap))
        }
        bar.setFrameOrigin(CGPoint(x: x, y: y))
        if bar.superview !== view {
            bar.removeFromSuperview()
            view.addSubview(bar)
        }
    }

    func change(_ new: Artwork) {
        if let art { past.append(art) }
        future.removeAll()
        restore(new)
    }

    func undo() {
        commitText()
        guard let old = past.popLast(), let art else { return }
        future.append(art)
        restore(old)
    }

    func redo() {
        guard let next = future.popLast(), let art else { return }
        past.append(art)
        restore(next)
    }

    private func restore(_ value: Artwork) {
        art = value
        // Only selection mode owns handles. The next stroke can start at the previous endpoint.
        if tool != .select { art?.selection = nil }
        refresh()
    }

    func clear() {
        commitText()
        if let art, !art.marks.isEmpty { change(Artwork(rect: art.rect)) }
    }

    func pick(_ tool: Tool, mosaicMode: Mosaic.Mode = .brush) {
        commitText()
        art?.selection = nil
        self.tool = tool
        if tool == .mosaic { self.mosaicMode = mosaicMode }
        if tool.isLine { arrowheads = tool.defaultArrowheads }
        if tool == .line { arrowStyle = .straight }
        refresh()
    }

    func select(_ rect: CGRect, window: Bool = false, marks: [Mark] = []) {
        commitText()
        single = nil
        windowBounds = window ? rect : nil
        art = Artwork(rect: rect, marks: marks)
        past.removeAll()
        future.removeAll()
        hover = nil
        tool = .select
        refresh()
    }

    private func selectDisplays(all: Bool) {
        updatePointer()
        let rect = all ? desktop : currentPanel?.canvas.viewport ?? desktop
        // A separately captured window has different pixels, so its crop history cannot replay on the desktop.
        guard let art, single == nil else {
            select(rect, marks: art?.marks ?? [])
            return
        }
        tool = .select
        if art.rect == rect {
            self.art?.selection = nil
            refresh()
        } else {
            change(Artwork(rect: rect, marks: art.marks))
        }
    }

    func selectWindow(at p: CGPoint) {
        guard let index = targets.firstIndex(where: { $0.rect.contains(p) }) else {
            if let screen = currentPanel?.canvas.display { select(screen.rect) }
            return
        }
        let target = targets[index]
        let rect = target.rect.intersection(desktop)
        // Recapturing after activation can lose open menus.
        guard targets[..<index].contains(where: { $0.rect.intersects(rect) }) else {
            select(rect, window: true)
            return
        }
        let scale = Artwork(rect: rect).scale(on: screens)
        loading = true
        select(rect, window: true)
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
        guard var next = art else { return }
        next.moveSelection(dx: dx, dy: dy)
        if next.marks != art?.marks { change(next) }
    }

    func startText(_ mark: Mark) {
        guard let first = mark.points.first, let rect = art?.rect else { return }
        let line = mark.tool.isLine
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
            let canvas = panels.first(where: { $0.canvas.viewport.contains(p) })?.canvas
                ?? currentPanel?.canvas
        else { return }
        let field = NSTextField(string: mark.text)
        field.setAccessibilityIdentifier(line ? "kiri.edit.label" : "kiri.edit.text")
        field.setAccessibilityLabel(line ? L("Line label") : L("Annotation text"))
        field.isBordered = false
        field.drawsBackground = false
        field.baseWritingDirection = .natural
        field.font = mark.font
        field.textColor = mark.color
        field.focusRingType = .none
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.frame = CGRect(
            x: p.x - canvas.viewport.minX - 2, y: p.y - canvas.viewport.minY,
            width: max(28, min(rect.maxX, canvas.viewport.maxX) - p.x + 2), height: ceil(mark.fontSize * 1.4))
        if !line && L10n.rtl {
            let left = max(rect.minX, canvas.viewport.minX)
            let right = mark.bounds.maxX - 6
            field.alignment = .right
            field.frame.origin.x = left - canvas.viewport.minX - 2
            field.frame.size.width = max(28, right - left + 4)
        }
        if line {
            let visible = rect.intersection(canvas.viewport)
            let width = min(visible.width, max(140, label.width + 30))
            let height = ceil(mark.fontSize * 1.4) + 6
            field.frame = CGRect(
                x: max(visible.minX, min(visible.maxX - width, p.x - width / 2)) - canvas.viewport.minX,
                y: max(visible.minY, min(visible.maxY - height, p.y - height / 2)) - canvas.viewport.minY,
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
        let right = mark.tool == .text && L10n.rtl ? mark.bounds.maxX : nil
        mark.text = field.currentEditor()?.string ?? field.stringValue
        if let right {
            let dx = right - mark.bounds.maxX
            mark.points[0].x += dx
        }
        self.field = nil
        typing = nil
        field.removeFromSuperview()
        tool = .select
        if !cancel, mark.tool.isLine {
            if mark.text.isEmpty { mark.labelFraction = 0.5 }
            put(mark)
        } else if !cancel, !mark.text.isEmpty {
            put(mark)
        } else if !cancel, art?.selection == .mark(mark.id) {
            deleteSelection()
        } else if !finished {
            refresh()
        }
    }

    func key(_ event: NSEvent) -> Bool {
        if editor?.attachedSheet != nil || editor?.dragButton.isDragging == true { return false }
        if editor?.writing == true { return true }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let modifiers = event.modifierFlags.intersection([.control, .option, .command, .shift])
        let cmd = modifiers.contains(.command)
        let shift = modifiers.contains(.shift)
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
                case "a" where modifiers == .command: editor.selectAll(nil)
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
        if modifiers == .control, key == "a" || key == "\u{1}" {
            guard art?.marks.isEmpty == false else { return true }
            tool = .select
            art?.selectAll()
            refresh()
            return true
        }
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
            case "a" where modifiers == .command || modifiers == [.shift, .command]:
                if let editor {
                    editor.resetCrop()
                } else {
                    selectDisplays(all: shift || sourceURL != nil)
                }
            case "c": output(save: false)
            case "s": output(save: true)
            case "z": if shift { redo() } else { undo() }
            case "y": redo()
            case ",": App.shared.showPreferences()
            case "w": finish()
            case "q": App.shared.quit()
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
            case "l": pick(.line)
            case "p": pick(.pen)
            case "t": pick(.text)
            case "b" where modifiers.isEmpty: pick(.redact)
            case "m" where modifiers.isEmpty: pick(.mosaic)
            case "\r", "\u{3}": output(save: editor != nil)
            case "\u{7f}", "\u{f728}": if shift { clear() } else { deleteSelection() }
            default: return false
            }
        }
        return true
    }

    var pngFilename: String {
        if let sourceURL { return L("%@ annotated", sourceURL.deletingPathExtension().lastPathComponent) + ".png" }
        return "Kiri " + Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + ".png"
    }

    func savePanel() -> NSSavePanel {
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.nameFieldStringValue = pngFilename
        if let sourceURL { dialog.directoryURL = sourceURL.deletingLastPathComponent() }
        return dialog
    }

    func exportPNG(_ art: Artwork) -> PNGExport {
        let layers = single.map { [$0] } ?? screens.filter { $0.rect.intersects(art.rect) }
        return PNGExport { [single] in art.render(layers, window: single) }
    }

    func output(save: Bool) {
        commitText()
        guard let art, !App.shared.busy else { return }
        if let editor {
            if save { editor.saveAs() } else { editor.copySelection() }
            return
        }
        var url: URL?
        if save {
            let dialog = savePanel()
            for panel in panels { panel.orderOut(nil) }
            guard dialog.runModal() == .OK, let target = dialog.url else {
                restoreEditor()
                return
            }
            url = target
        }
        let png = previewPNG(art, reuse: preparedPreview)
        if let url {
            App.shared.busy = true
            Task {
                defer { App.shared.busy = false }
                do {
                    try await png.save(to: url)
                    finish()
                } catch {
                    restoreEditor(error: error)
                }
            }
        } else {
            Clipboard.copy(png, to: clipboard) { outcome in
                if case .failed = outcome { NSApp.presentError(CocoaError(.fileWriteUnknown)) }
            }
            finish()
        }
    }

    func restoreEditor(error: Error? = nil) {
        guard !finished else { return }
        for panel in panels { panel.orderFrontRegardless() }
        currentPanel?.makeKeyAndOrderFront(nil)
        if let error {
            let alert = NSAlert(error: error)
            alert.window.level = .screenSaver
            alert.runModal()
        }
    }
}
