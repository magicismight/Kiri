import AppKit

struct Gesture {
    enum Action {
        case frame
        case resize(Int)
        case pan, move
        case corner(Int)
        case endpoint(Int)
        case draw
    }
    let action: Action
    let origin: CGPoint
    let original: Artwork?
}

extension Session {
    var changingEndpoint: Bool {
        if case .endpoint = gesture?.action { return true }
        return false
    }

    func hitHandle(_ p: CGPoint) -> Int? {
        art?.rect.handles.enumerated().first(where: { i, q in i != 4 && abs(q.x - p.x) <= 6 && abs(q.y - p.y) <= 6
        })?.offset
    }

    enum Control {
        case port(Side)
        case corner(Int)
        case endpoint(Int)
    }

    func control(at p: CGPoint) -> Control? {
        guard let art, let mark = art.selected, art.rect.insetBy(dx: -2, dy: -2).contains(p) else { return nil }
        if mark.acceptsConnections {
            let r = mark.outerBounds
            for side in Side.allCases where side.point(on: r, outset: 4).distance(to: p) <= 8 {
                return .port(side)
            }
            if mark.tool == .box {
                let handles = r.insetBy(dx: -4, dy: -4).handles
                for i in [0, 2, 6, 8] where handles[i].distance(to: p) <= 8 { return .corner(i) }
            }
        } else if mark.tool == .arrow {
            for i in mark.points.indices where mark.points[i].distance(to: p) <= 8 { return .endpoint(i) }
        }
        return nil
    }

    func down(at p: CGPoint, clicks: Int = 1) {
        guard !loading, gesture == nil else { return }
        pointer = p
        if field != nil {
            commitText()
            return
        }
        let action: Gesture.Action
        if let control = control(at: p), let mark = art?.selected {
            switch control {
            case .port(let side):
                let start = side.point(on: mark.outerBounds)
                draft = Mark(
                    tool: .arrow, color: mark.color, width: width, fontSize: fontSize,
                    points: [start, start], arrowStyle: arrowStyle, start: Connection(id: mark.id, side: side))
                action = .draw
            case .corner(let i): action = .corner(i)
            case .endpoint(let i): action = .endpoint(i)
            }
        } else if let i = hitHandle(p) {
            art?.selection = nil
            action = .resize(i)
        } else if let current = art, current.rect.contains(p) {
            if tool == .select {
                let hit = current.hit(p)
                art?.selection = hit?.id
                if clicks == 2, let hit, hit.tool == .text {
                    startText(hit)
                    return
                }
                action = hit == nil ? .pan : .move
            } else {
                var mark = Mark(
                    tool: tool, color: color, width: tool == .text ? borderWidth : width,
                    fontSize: fontSize, points: [p])
                if tool == .text {
                    mark.border = border
                    startText(mark)
                    return
                }
                if tool == .arrow {
                    mark.arrowStyle = arrowStyle
                    mark.start = current.connection(near: p, excluding: nil)
                    mark.points = [current.resolve(mark.start) ?? p, p]
                }
                draft = mark
                action = .draw
            }
        } else {
            guard limit.contains(p) else { return }
            art?.selection = nil
            action = .frame
        }
        gesture = Gesture(action: action, origin: p, original: art)
        hover = nil
        bar.removeFromSuperview()
        redraw()
    }

    func drag(to point: CGPoint) {
        guard let gesture else { return }
        pointer = point
        let a = gesture.origin
        let p = limit.clamp(point)
        let previous = gesture.original
        let constrained = previous?.rect.clamp(p) ?? p
        switch gesture.action {
        case .frame:
            art = Artwork(rect: CGRect(from: a, to: p), marks: previous?.marks ?? [])
        case .resize(let i):
            if let previous { art?.rect = previous.rect.resized(at: i, to: p) }
        case .pan:
            guard let r = previous?.rect else { return }
            let dx = max(limit.minX - r.minX, min(limit.maxX - r.maxX, p.x - a.x))
            let dy = max(limit.minY - r.minY, min(limit.maxY - r.maxY, p.y - a.y))
            art?.rect = r.offsetBy(dx: dx, dy: dy)
        case .move, .corner, .endpoint:
            guard let previous, var mark = previous.selected else { return }
            switch gesture.action {
            case .move:
                mark.move(dx: p.x - a.x, dy: p.y - a.y, within: previous.rect)
            case .corner(let i):
                let handle = mark.bounds.handles[i]
                let newPoint = previous.rect.clamp(CGPoint(x: handle.x + p.x - a.x, y: handle.y + p.y - a.y))
                let r = mark.bounds.resized(at: i, to: newPoint)
                if r.width >= 3, r.height >= 3 { mark.points = [r.origin, CGPoint(x: r.maxX, y: r.maxY)] }
            case .endpoint(let i):
                if a.distance(to: p) >= 2 {
                    setEnd(i, on: &mark, at: constrained, in: previous)
                }
            default: break
            }
            art?.replace(mark)
        case .draw:
            guard let previous else { return }
            if draft?.tool == .pen {
                if draft?.points.last != constrained { draft?.points.append(constrained) }
            } else if var arrow = draft, arrow.tool == .arrow {
                setEnd(1, on: &arrow, at: constrained, in: previous)
                draft = arrow
            } else {
                draft?.points = [a, constrained]
            }
        }
        redraw()
    }

    private func setEnd(_ i: Int, on arrow: inout Mark, at p: CGPoint, in art: Artwork) {
        let link = art.connection(near: p, excluding: i == 0 ? arrow.end?.id : arrow.start?.id)
        if i == 0 { arrow.start = link } else { arrow.end = link }
        arrow.points[i] = art.resolve(link) ?? p
    }

    func up(at p: CGPoint) {
        guard let gesture else { return }
        drag(to: p)
        self.gesture = nil
        let before = gesture.original
        if let draft {
            self.draft = nil
            if draft.tool == .arrow
                && (gesture.origin.distance(to: p) < 3 || draft.points[0].distance(to: draft.points[1]) < 5)
                || draft.tool == .box && (draft.bounds.width < 2 || draft.bounds.height < 2)
            {
                refresh()
                return
            }
            put(draft)
            return
        }
        if case .frame = gesture.action, gesture.origin.distance(to: p) < 3 {
            art = before
            if before == nil {
                selectWindow(at: gesture.origin)
                return
            }
        } else if let current = art, current.rect.width >= 2, current.rect.height >= 2,
            screens.contains(where: { $0.rect.intersects(current.rect) })
        {
            if let before, before.rect != current.rect || before.selected != current.selected {
                past.append(before)
                future.removeAll()
            }
        } else {
            art = before
        }
        refresh()
    }
}
