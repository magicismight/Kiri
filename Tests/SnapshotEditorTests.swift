import AppKit

extension Smoke {
    @MainActor static func exerciseSnapshotEditor(board: NSPasteboard) throws {
        let image = try AgentCLI.readPNG(URL(fileURLWithPath: "site/frame.png")).image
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
        let editor = s.editor!
        precondition(editor.sourceBounds == left.rect && editor.layers[0].image === image)
        let canvas = editor.canvas
        precondition(editor.isVisible && canvas.viewport.contains(base) && !s.bar.isHidden)
        editor.setContentSize(NSSize(width: 720, height: 480))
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
        // Moving a mark on the scaled canvas must preserve the original connection.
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
        press("kiri.preview.fit", in: editor)
        precondition(canvas.viewport.contains(left.rect) && s.art!.rect == crop && !s.bar.isHidden)
        press("kiri.preview.copy", in: editor)
        let cropped = NSBitmapImageRep(data: board.data(forType: .png)!)!
        precondition(cropped.pixelsWide == 272 && cropped.pixelsHigh == 320)
        precondition(s.editor === editor && s.art!.rect == crop)
        editor.resetCrop()
        precondition(s.art!.rect == left.rect && s.art!.marks == initial.marks)
        mouse(.leftMouseDown, CGPoint(x: -262, y: 114), clicks: 2)
        precondition(s.typing?.id == text.id)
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
        s.pick(.pen)
        drag(CGPoint(x: -255, y: 180), CGPoint(x: -230, y: 195))
        precondition(s.art?.selected?.tool == .pen)
        press("kiri.preview.copy", in: editor)
        let expected = PNG.encode(s.art!.render([left], window: nil)!)!
        precondition(board.data(forType: .png) == expected)
        press("kiri.preview.cancel", in: editor)
        precondition(s.finished && s.editor == nil)

        // A clicked window stays bounded by the original window, even when its
        // pixels were taken directly from a larger frozen display.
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

        // An isolated shot of an obscured window takes precedence over screen pixels.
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
        precondition(board.data(forType: .png) == PNG.encode(occluded.single!.image))
        occluded.finish()

        let multi = Session([left, right])
        multi.clipboard = board
        multi.select(CGRect(x: -80, y: 40, width: 200, height: 160))
        multi.previewSelection()
        precondition(multi.editor!.layers.count == 2 && multi.limit == left.rect.union(right.rect))
        multi.finish()
        print(
            "Passed snapshot editing, scaled gestures, crop history, restored marks, window and display bounds"
        )
    }
}
