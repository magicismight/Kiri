import AppKit

extension Smoke {
    @MainActor static func exerciseLineStyles(_ screen: Display) throws {
        let s = Session([screen])
        defer { s.finish() }
        s.select(screen.rect)
        let a = CGPoint(x: screen.rect.minX + 60, y: screen.rect.minY + 80)
        let b = CGPoint(x: a.x + 360, y: a.y)
        func choose(_ name: String, _ value: String, menu: NSMenu? = nil) {
            let rows = (menu ?? s.bar.styleMenu()!).item(withTitle: name)!.submenu!
            precondition(rows.items.filter { $0.state == .on }.count == 1)
            let item = rows.item(withTitle: value)!
            precondition(item.image != nil && NSApp.sendAction(item.action!, to: item.target, from: item))
            precondition(
                s.bar.styleMenu()!.item(withTitle: name)!.submenu!.item(withTitle: value)!.state == .on)
        }

        // Configure a line before drawing it, then right-click a gap between its dashes.
        s.pick(.arrow, arrowheads: Arrowheads.none)
        choose("Line Style", "Dashed")
        s.apply(.width(4))
        s.down(at: a)
        s.drag(to: b)
        let draft = s.draft!
        s.up(at: b)
        let line = s.art!.selected!
        precondition(line == draft && line.pattern == .dashed && line.arrowheads == .none)
        let gap = CGPoint(x: a.x + 19, y: a.y)
        func covered(_ path: NSBezierPath, _ point: CGPoint) -> Bool {
            path.cgPath.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(
                point)
        }
        precondition(!covered(line.strokePath, gap) && line.contains(gap))
        s.pick(.select)
        let menu = s.lineMenu(at: gap)!
        precondition(s.art?.selection == line.id)
        choose("Arrowheads", "Both", menu: menu)
        let both = s.art!.selected!
        let left = CGPoint(x: a.x + 13, y: a.y + 7)
        let right = CGPoint(x: b.x - 13, y: b.y - 7)
        precondition(covered(both.strokePath, left) && covered(both.strokePath, right))
        choose("Arrowheads", "Start")
        let start = s.art!.selected!
        precondition(covered(start.strokePath, left) && !covered(start.strokePath, right))
        s.undo()
        precondition(s.art?.selected == both)
        s.redo()
        precondition(s.art?.selected == start)

        var labeled = start
        labeled.text = "Note"
        labeled.labelBackground = .white
        s.put(labeled)
        for path in ArrowStyle.allCases {
            choose("Path", path.rawValue)
            let before = s.art!.selected!
            var renders = Set<Data>()
            for pattern in LinePattern.allCases {
                choose("Line Style", pattern.rawValue.capitalized)
                let updated = s.art!.selected!
                precondition(
                    updated.id == line.id && updated.points == before.points && updated.arrowStyle == path)
                precondition(updated.labelRect == before.labelRect && updated.labelBackground == .white)
                precondition(updated.arrowheads == .start && updated.pattern == pattern)
                let image = s.art!.render([screen], window: nil)!
                renders.insert(image.dataProvider!.data! as Data)
            }
            precondition(renders.count == LinePattern.allCases.count)
        }

        let json =
            #"[{"type":"line","from":[20,10],"to":[180,70],"pattern":"dash-dot","style":"elbow","arrowheads":"both"}]"#
        let canvas = CGRect(x: 0, y: 0, width: 200, height: 100)
        let mark = try AgentMark.parse(Data(json.utf8))[0].mark(in: canvas, index: 0)
        precondition(mark.pattern == .dashDot && mark.arrowheads == .both && mark.arrowStyle == .elbow)
        for invalid in ["dash-dot", "both"] {
            let data = Data(json.replacingOccurrences(of: invalid, with: "unknown").utf8)
            do {
                _ = try AgentMark.parse(data)[0].mark(in: canvas, index: 0)
                preconditionFailure("Accepted an invalid line option")
            } catch let error as AgentError {
                precondition(error.code == "invalid_marks")
            }
        }
        print("Passed line patterns, gap selection, endpoint styles, labels, undo, export and agent input")
    }
}
