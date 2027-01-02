import AppKit

extension Smoke {
    @MainActor static func exerciseRepeatedDrawing(_ screen: Display) {
        let s = Session([screen])
        defer { s.finish() }
        let a = CGPoint(x: screen.rect.minX + 50, y: screen.rect.minY + 60)
        let b = CGPoint(x: a.x + 140, y: a.y + 80)
        let c = CGPoint(x: b.x + 80, y: b.y + 70)
        let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        for tool in [Tool.box, .arrow, .line, .pen, .redact, .mosaic] {
            s.select(screen.rect)
            s.pick(tool, mosaicMode: .rectangle)
            if !tool.isMask { s.apply(.color(.red)) }
            s.down(at: a)
            s.up(at: b)
            let first = s.art!.marks[0]
            precondition(first.tool == tool && s.tool == tool && s.art?.selection == nil)
            if !tool.isMask { s.apply(.color(.blue)) }
            s.down(at: b)
            s.up(at: c)
            let marks = s.art!.marks
            precondition(marks.count == 2 && marks[0] == first && marks[1].points == [b, c])
            precondition(marks[1].tool == tool && s.tool == tool && s.art?.selection == nil)
            if !tool.isMask { precondition(marks[1].color == .blue) }
            if tool.isLine { precondition(marks[1].arrowheads == (tool == .line ? .none : .end)) }
            s.undo()
            precondition(s.tool == tool && s.art?.marks == [first])
            s.redo()
            precondition(s.tool == tool && s.art?.marks == marks && s.art?.selection == nil)
            s.down(at: c)
            s.drag(to: a)
            precondition(s.key(escape) && s.tool == tool && s.draft == nil && s.art?.marks == marks)
            precondition(s.key(escape) && s.tool == .select && !s.finished)
            let mid = CGPoint(x: (b.x + c.x) / 2, y: (b.y + c.y) / 2)
            s.down(at: mid)
            s.up(at: mid)
            precondition(s.art?.selected == marks[1])
        }
        print("Passed consecutive strokes, shared endpoints, tool history, cancellation and selection")
    }

    @MainActor static func exerciseSelectAll(_ screen: Display, _ other: Display) {
        let s = Session([screen, other])
        s.panels = s.screens.map { Overlay(display: $0, session: s) }
        defer { s.finish() }
        func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            return s.key(event)
        }
        precondition(key("a", 0, .control) && s.art == nil)
        precondition(key("a", 0, .command) && s.art?.rect == s.currentPanel?.canvas.viewport)
        precondition(s.art?.rect != s.desktop && s.past.isEmpty)
        let crop = screen.rect.insetBy(dx: 30, dy: 30)
        s.select(crop)
        precondition(key("a", 0, .control) && s.art?.rect == crop && s.art?.selection == nil)
        precondition(key("a", 0) && s.tool == .arrow)
        let p = CGPoint(x: screen.rect.minX + 70, y: screen.rect.minY + 70)
        let box = Mark(tool: .box, color: .blue, width: 4, fontSize: 18,
                       points: [p, CGPoint(x: p.x + 100, y: p.y + 100)])
        s.put(box)
        precondition(key("a", 0, .control) && s.art?.selected == box)
        let start = Connection(id: box.id, side: .right)
        let arrow = Mark(tool: .arrow, color: .red, width: 2, fontSize: 18,
                         points: [s.art!.resolve(start)!, CGPoint(x: p.x + 260, y: p.y + 50)],
                         text: "Link", start: start)
        s.put(arrow)
        let original = s.art!
        let count = s.past.count
        precondition(!key("a", 0, [.command, .control]) && s.art?.rect == crop)
        precondition(!key("a", 0, [.command, .option]) && s.art?.rect == crop)
        precondition(key("a", 0, .command) && s.art?.rect == s.currentPanel?.canvas.viewport)
        precondition(s.art?.marks == original.marks && s.art?.selection == nil && s.past.count == count + 1)
        precondition(key("A", 0, [.command, .shift]) && s.art?.rect == s.desktop)
        precondition(key("A", 0, [.command, .shift]) && s.past.count == count + 2)
        s.undo()
        s.undo()
        precondition(s.art?.rect == crop && s.art?.marks == original.marks && s.future.count == 2)
        s.pick(.pen)
        precondition(key("\u{1}", 0, .control))
        precondition(s.tool == .select && s.art?.selection == .all && s.art?.rect == crop)
        precondition(s.past.count == count && s.future.count == 2)
        let before = original.render([screen], window: nil)!
        let selected = s.art!.render([screen], window: nil)!
        precondition(before.dataProvider!.data! as Data == selected.dataProvider!.data! as Data)
        precondition(key("", 124, .shift))
        precondition(s.art?.marks[0].points[0].x == p.x + 10 && s.art?.marks[1].start == start)
        precondition(s.art?.marks[1].points[0] == s.art?.resolve(start))
        precondition(s.art?.marks[1].labelRect == original.marks[1].labelRect.offsetBy(dx: 10, dy: 0))
        s.undo()
        let center = CGPoint(x: p.x + 50, y: p.y + 50)
        s.down(at: center)
        s.up(at: CGPoint(x: center.x + 12, y: center.y + 15))
        precondition(s.art?.selection == .all && s.art?.marks[0].points[0].x == p.x + 12)
        precondition(s.art?.marks[1].points[0] == s.art?.resolve(start))
        precondition(s.art?.rect == original.rect && s.past.count == count + 1)
        s.undo()
        precondition(s.art?.marks == original.marks && s.art?.selection == .all)
        s.apply(.color(.green))
        precondition(s.art!.marks.allSatisfy { $0.color == .green } && s.art?.selection == .all)
        s.undo()
        precondition(key("\u{7f}", 51) && s.art!.marks.isEmpty && s.art?.selection == nil)
        s.undo()
        precondition(s.art?.marks == original.marks && s.art?.selection == .all)
        precondition(key("\u{1b}", 53) && s.art?.selection == nil && !s.finished)
        s.single = screen
        precondition(key("A", 0, [.command, .shift]) && s.single == nil && s.art?.rect == s.desktop)
        precondition(s.art?.marks == original.marks && s.past.isEmpty && s.future.isEmpty)
        print("Passed display selection, annotation selection, grouped drag, connected labels, nudge, style, delete and undo")
    }
}
