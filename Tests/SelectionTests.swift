import AppKit

extension Smoke {
    @MainActor static func exerciseSelectAll(_ screen: Display) {
        let s = Session([screen])
        defer { s.finish() }
        func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            return s.key(event)
        }
        s.select(screen.rect)
        precondition(key("a", 0, .control) && s.tool == .select && s.art?.selection == nil)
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
        s.pick(.pen)
        precondition(key("\u{1}", 0, .control))
        precondition(s.tool == .select && s.art?.selection == .all && s.past.count == count)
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
        print("Passed Control-A, grouped drag, connected labels, nudge, style, delete and undo")
    }
}
