import AppKit

extension Smoke {
    @MainActor static func exerciseSnapshotEditor(board: NSPasteboard) async throws {
        let image = try AgentCLI.readPNG(URL(fileURLWithPath: "docs/frame.png")).image
        let left = Display(rect: CGRect(x: -320, y: -40, width: 320, height: 320), scale: 2, image: image)
        let right = Display(rect: CGRect(x: 0, y: 0, width: 320, height: 320), scale: 2, image: image)
        let s = Session([left, right])
        s.clipboard = board
        let base = left.rect.insetBy(dx: 20, dy: 24)
        s.select(base)
        let box = Mark(
            tool: .box, color: .red, width: 3, fontSize: 18,
            points: [CGPoint(x: -280, y: 10), CGPoint(x: -220, y: 60)])
        let text = Mark(
            tool: .text, color: .red, width: 3, fontSize: 18,
            points: [CGPoint(x: -275, y: 105)], text: "One")
        let link = Connection(id: box.id, side: .right)
        var arrow = Mark(
            tool: .arrow, color: .red, width: 3, fontSize: 18,
            points: [s.art!.rect.origin, CGPoint(x: -80, y: 50)], start: link)
        s.put(box)
        arrow.points[0] = s.art!.resolve(link)!
        s.put(arrow)
        s.put(text)
        s.pick(.select)
        s.previewSelection()
        await Clipboard.pendingWrite(to: board)?.value
        let editor = s.editor!
        precondition(editor.sourceBounds == left.rect && editor.layers[0].image === image)
        let canvas = editor.canvas
        precondition(editor.isVisible && canvas.viewport.contains(base) && !s.bar.isHidden)
        editor.setContentSize(editor.contentMinSize)
        let buttons = editor.contentView!.subviews.compactMap { $0 as? NSButton }
        let copy = buttons.first { $0.accessibilityIdentifier() == "kiri.preview.copy" }!
        let fit = editor.viewMode
        let dragButton = editor.dragButton
        precondition(dragButton.image != nil && !dragButton.isHidden && dragButton.isEnabled)
        precondition(copy.frame.maxX < dragButton.frame.minX && copy.frame.midY == dragButton.frame.midY)
        precondition(!fit.isHidden && fit.selectedSegment == 0 && fit.window === editor)
        precondition(!s.bar.subviews.contains { $0 is NSGlassEffectContainerView })
        func checkFlatGroups(_ view: NSView) {
            guard !(view is NSButton) else { return }
            precondition(view.shadow == nil && !(view is NSGlassEffectView))
            precondition(view.layer?.sublayers?.contains { $0.shadowOpacity > 0 } != true)
            view.subviews.forEach { checkFlatGroups($0) }
        }
        checkFlatGroups(s.bar)
        precondition(buttons.allSatisfy { !$0.frame.intersects(s.bar.frame) })
        editor.setContentSize(NSSize(width: 720, height: 480))
        precondition(buttons.allSatisfy { !$0.frame.intersects(s.bar.frame) })
        let file = try draggedFile(from: editor)
        let capture = try Data(contentsOf: file)
        dragButton.finishDrag([])
        precondition(file.lastPathComponent.hasPrefix("Kiri ") && capture == board.data(forType: .png))
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) {
            let local = CGPoint(x: point.x - canvas.viewport.minX, y: point.y - canvas.viewport.minY)
            let event = NSEvent.mouseEvent(
                with: type, location: canvas.convert(local, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: editor.windowNumber, context: nil,
                eventNumber: 1, clickCount: clicks, pressure: 1)!
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        func drag(_ a: CGPoint, _ b: CGPoint) {
            mouse(.leftMouseDown, a)
            mouse(.leftMouseDragged, b)
            mouse(.leftMouseUp, b)
        }
        drag(CGPoint(x: -250, y: 30), CGPoint(x: -235, y: 40))
        precondition(s.art!.marks[0].bounds == box.bounds.offsetBy(dx: 15, dy: 10))
        precondition(s.art!.marks[1].points[0] == s.art!.resolve(link))
        let blank = CGPoint(x: -70, y: 162)
        drag(blank, CGPoint(x: -80, y: 172))
        precondition(s.art?.rect == base.offsetBy(dx: -10, dy: 10) && s.gesture == nil)
        s.undo()
        precondition(s.art?.rect == base)
        let initial = s.art!
        let history = s.past.count
        precondition(s.hitHandle(base.origin) == 0 && !s.bar.isHidden)
        let nearEdge = CGPoint(x: base.minX + 1, y: base.minY + 45)
        precondition(s.hitHandle(nearEdge) == 3)
        drag(nearEdge, nearEdge)
        precondition(s.art?.rect == base && s.past.count == history)
        drag(base.origin, CGPoint(x: -160, y: 90))
        let intermediate = s.art!.rect
        precondition(s.past.count == history + 1 && s.hitHandle(intermediate.handles[8]) == 8)
        drag(s.art!.rect.handles[8], CGPoint(x: -24, y: 250))
        let crop = CGRect(x: -160, y: 90, width: 136, height: 160)
        precondition(s.art!.rect == crop && s.past.count == history + 2 && s.editor === editor)
        precondition(canvas.viewport.contains(crop) && !s.bar.isHidden && s.art!.marks == initial.marks)
        s.undo()
        precondition(s.art!.rect == intermediate)
        s.undo()
        precondition(s.art!.rect == base)
        s.redo()
        s.redo()
        fit.selectedSegment = 1
        precondition(fit.sendAction(fit.action, to: fit.target))
        precondition(canvas.viewport.contains(left.rect) && s.art!.rect == crop && !s.bar.isHidden)
        press("kiri.preview.copy", in: editor)
        await Clipboard.pendingWrite(to: board)?.value
        let cropped = NSBitmapImageRep(data: board.data(forType: .png)!)!
        precondition(cropped.pixelsWide == 272 && cropped.pixelsHigh == 320)
        precondition(s.editor === editor && s.art!.rect == crop)
        func pressA(_ modifiers: NSEvent.ModifierFlags) -> Bool {
            s.key(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: editor.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                isARepeat: false, keyCode: 0)!)
        }
        precondition(pressA(.control) && s.art?.selection == .all && s.art?.rect == crop)
        precondition(pressA(.command) && s.art?.selection == nil)
        precondition(fit.isHidden && s.art!.rect == left.rect && s.art!.marks == initial.marks)
        mouse(.leftMouseDown, CGPoint(x: -262, y: 114), clicks: 2)
        precondition(s.typing?.id == text.id)
        precondition(!pressA(.control) && s.art?.selected?.id == text.id)
        s.field!.stringValue = "Two"
        s.field!.currentEditor()?.string = "Two"
        s.commitText()
        s.apply(.border(.blue))
        precondition(s.art?.selected?.id == text.id && s.art?.selected?.border == .blue)
        precondition(s.art?.selected?.text == "Two")
        let midpoint = LineRoute(s.art!.marks[1]).point(at: 0.5)
        mouse(.leftMouseDown, midpoint, clicks: 2)
        precondition(s.typing?.id == arrow.id)
        s.field!.stringValue = "Here"
        s.field!.currentEditor()?.string = "Here"
        s.commitText()
        s.apply(.arrow(.elbow))
        s.apply(.pattern(.dashDot))
        s.apply(.arrowheads(.both))
        let edited = s.art!.selected!
        precondition(edited.arrowStyle == .elbow && edited.text == "Here")
        precondition(edited.pattern == .dashDot && edited.arrowheads == .both)
        precondition(edited.points[0] == s.art!.resolve(link))
        precondition(s.art?.selected?.start == link)
        press("kiri.tool.line", in: editor)
        let joint = CGPoint(x: -175, y: 173)
        drag(CGPoint(x: -290, y: 173), joint)
        drag(joint, CGPoint(x: -175, y: 221))
        let lines = s.art!.marks.suffix(2)
        precondition(s.tool == .line && lines.allSatisfy { $0.tool == .line && $0.arrowheads == .none })
        precondition(lines.first?.points.last == joint && lines.last?.points.first == joint)
        mouse(.leftMouseDown, CGPoint(x: -210, y: 173), clicks: 2)
        precondition(s.typing?.id == lines.first?.id)
        s.commitText(cancel: true)
        precondition(s.tool == .select && s.art?.selected == lines.first)
        s.pick(.pen)
        drag(CGPoint(x: -255, y: 180), CGPoint(x: -230, y: 195))
        precondition(s.art?.marks.last?.tool == .pen && s.tool == .pen && s.art?.selection == nil)
        s.pick(.mosaic)
        let stroke = [CGPoint(x: -240, y: 160), CGPoint(x: -178, y: 130), CGPoint(x: -195, y: 92)]
        mouse(.leftMouseDown, stroke[0])
        mouse(.leftMouseDragged, stroke[1])
        mouse(.leftMouseUp, stroke[2])
        precondition(s.art?.marks.last?.points == stroke && s.isPaintingMosaic)
        drag(blank, blank)
        precondition(s.art?.marks.last?.points == [blank])
        s.undo()
        precondition(s.art?.marks.last?.points == stroke && s.isPaintingMosaic)
        press("kiri.preview.copy", in: editor)
        await Clipboard.pendingWrite(to: board)?.value
        let expected = PNG.encode(s.art!.render([left], window: nil)!)!
        precondition(board.data(forType: .png) == expected)
        press("kiri.preview.cancel", in: editor)
        precondition(s.finished && s.editor == nil)

        let window = WindowTarget(rect: base, id: 0, owner: 0, app: "Fixture", title: "")
        let w = Session([left], targets: [window])
        w.clipboard = board
        w.selectWindow(at: blank)
        w.down(at: base.origin)
        w.up(at: CGPoint(x: -220, y: 40))
        w.previewSelection()
        let windowEditor = w.editor!
        precondition(windowEditor.sourceBounds == base && w.single == nil)
        windowEditor.resetCrop()
        precondition(w.art!.rect == base)
        windowEditor.performClose(nil)
        precondition(w.finished)

        let occluded = Session([left])
        occluded.clipboard = board
        let region = left.rect.insetBy(dx: 80, dy: 80)
        occluded.select(region.insetBy(dx: 20, dy: 20))
        occluded.single = Display(
            rect: region, scale: 2, image: image.cropping(to: CGRect(x: 0, y: 0, width: 320, height: 320))!)
        occluded.previewSelection()
        precondition(occluded.editor!.layers[0].image === occluded.single!.image && occluded.limit == region)
        occluded.editor!.resetCrop()
        occluded.previewSelection()
        await Clipboard.pendingWrite(to: board)?.value
        precondition(board.data(forType: .png) == PNG.encode(occluded.single!.image))
        occluded.finish()

        let multi = Session([left, right])
        multi.clipboard = board
        multi.select(CGRect(x: -80, y: 40, width: 200, height: 160))
        multi.previewSelection()
        precondition(multi.editor!.layers.count == 2 && multi.limit == left.rect.union(right.rect))
        multi.finish()
        await Clipboard.pendingWrite(to: board)?.value
        print(
            "Passed snapshot editing, scaled gestures, crop history, restored marks, window and display bounds"
        )
    }
}
