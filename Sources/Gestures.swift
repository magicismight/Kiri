import AppKit

struct Gesture {
    enum Action {
        case frame
        case resize(Int)
        case pan, move, bend, label
        case corner(Int)
        case endpoint(Int)
        case draw
    }
    let action: Action
    let origin: CGPoint
    let original: Artwork?
    var straightStart: CGPoint?
    var panned = false

    var isDragging: Bool {
        if case .pan = action { return panned }
        return true
    }
}

extension Session {
    var changingEndpoint: Bool {
        if case .endpoint = gesture?.action { return true }
        return false
    }

    private func canStartMask(at point: CGPoint, in rect: CGRect) -> Bool {
        tool.isMask && rect.clamp(point) == point
    }

    func hitHandle(_ p: CGPoint) -> Int? {
        guard let r = art?.rect, !canStartMask(at: p, in: r) else { return nil }
        let radius = 6 * (editor?.canvasUnit ?? 1)
        if let index = r.handles.enumerated().first(where: { i, q in
            i != 4 && abs(q.x - p.x) <= radius && abs(q.y - p.y) <= radius
        })?.offset { return index }
        guard editor != nil, tool == .select, r.insetBy(dx: -radius, dy: -radius).contains(p) else { return nil }
        if abs(r.minY - p.y) <= radius / 2 { return 1 }
        if abs(r.maxY - p.y) <= radius / 2 { return 7 }
        if abs(r.minX - p.x) <= radius / 2 { return 3 }
        if abs(r.maxX - p.x) <= radius / 2 { return 5 }
        return nil
    }

    enum Control {
        case port(Side)
        case bend
        case corner(Int)
        case endpoint(Int)
    }

    func control(at p: CGPoint) -> Control? {
        guard let art, let mark = art.selected, art.rect.insetBy(dx: -2, dy: -2).contains(p) else { return nil }
        let radius = 8 * (editor?.canvasUnit ?? 1)
        if mark.acceptsConnections {
            let r = mark.outerBounds
            for side in Side.allCases where side.point(on: r, outset: 4).distance(to: p) <= radius {
                return .port(side)
            }
        }
        if mark.hasCorners {
            let handles = mark.outerBounds.insetBy(dx: -4, dy: -4).handles
            for i in [0, 2, 6, 8] where handles[i].distance(to: p) <= radius { return .corner(i) }
        } else if mark.tool == .arrow {
            for i in mark.points.indices where mark.points[i].distance(to: p) <= radius { return .endpoint(i) }
            if mark.hitsBend(p, radius: radius) { return .bend }
        }
        return nil
    }

    func down(at p: CGPoint, clicks: Int = 1) {
        guard !loading, !finished, editor?.writing != true, editor?.attachedSheet == nil, gesture == nil else { return }
        pointer = p
        if field != nil {
            commitText()
            return
        }
        if tool == .select, let current = art, current.rect.contains(p) {
            // Only the stroke of a rectangle blocks the double-click shortcut.
            let mark = current.marks.last { $0.contains(p) }
            if clicks == 2, var hit = mark, hit.tool == .arrow || hit.tool == .text {
                art?.selection = .mark(hit.id)
                if hit.tool == .arrow && hit.text.isEmpty {
                    hit.labelFraction = LineRoute(hit).fraction(near: p)
                }
                startText(hit)
                return
            }
            if mark == nil, control(at: p) == nil, hitHandle(p) == nil {
                if clicks == 2 {
                    previewSelection()
                    return
                }
                if clicks == 1, previewPreparation == nil { preparePreview(current) }
            }
        }
        let action: Gesture.Action
        if let control = control(at: p), let mark = art?.selected {
            switch control {
            case .port(let side):
                let start = side.point(on: mark.outerBounds)
                draft = Mark(
                    tool: .arrow, color: mark.color, width: width, fontSize: fontSize,
                    points: [start, start], arrowStyle: arrowStyle, start: Connection(id: mark.id, side: side),
                    arrowheads: arrowheads, pattern: pattern)
                action = .draw
            case .bend: action = .bend
            case .corner(let i): action = .corner(i)
            case .endpoint(let i): action = .endpoint(i)
            }
        } else if let i = hitHandle(p) {
            art?.selection = nil
            action = .resize(i)
        } else if let current = art, current.rect.contains(p) || canStartMask(at: p, in: current.rect) {
            if tool == .select {
                if let hit = current.hit(p) {
                    if current.selection == .all {
                        action = .move
                    } else {
                        art?.selection = .mark(hit.id)
                        action = hit.labelRect.contains(p) ? .label : .move
                    }
                } else {
                    if current.selection != nil {
                        art?.selection = nil
                        refresh()
                    }
                    action = .pan
                }
            } else {
                var mark = Mark(
                    tool: tool, color: color, width: tool == .text ? borderWidth : width,
                    fontSize: fontSize, points: [p], blockSize: blockSize)
                if tool == .mosaic {
                    mark.mosaicMode = mosaicMode
                    if mark.isMosaicBrush { mark.width = brushSize }
                }
                if tool == .text {
                    mark.border = border
                    startText(mark)
                    return
                }
                if tool == .arrow {
                    mark.arrowStyle = arrowStyle
                    mark.arrowheads = arrowheads
                    mark.pattern = pattern
                    mark.start = current.connection(near: p, excluding: nil)
                    mark.points = [current.resolve(mark.start) ?? p, p]
                }
                draft = mark
                action = .draw
            }
        } else {
            guard !isPaintingMosaic, limit.contains(p), editor == nil || tool == .select else { return }
            art?.selection = nil
            action = .frame
        }
        gesture = Gesture(action: action, origin: p, original: art)
        hover = nil
        // A double-click starts as a possible pan. Keep the toolbar in place until the crop moves.
        if gesture?.isDragging == false { return }
        if art != nil, editor == nil { bar.isHidden = true }
        redraw()
    }

    func drag(to point: CGPoint, shift: Bool = false) {
        guard let gesture else { return }
        let oldCrop = art?.rect
        let oldDamage = dragBounds(gesture.action)
        pointer = point
        let a = gesture.origin
        let p = limit.clamp(point)
        let previous = gesture.original
        let constrained = previous?.rect.clamp(p) ?? p
        switch gesture.action {
        case .frame:
            art = Artwork(rect: CGRect(from: a, to: p), marks: previous?.marks ?? [])
        case .resize(let i):
            if let previous {
                // Grabbing near the edge must not shift the crop on a plain click.
                let handle = previous.rect.handles[i]
                let target = editor == nil ? p : limit.clamp(
                    CGPoint(x: handle.x + (point.x - a.x), y: handle.y + (point.y - a.y)))
                art?.rect = previous.rect.resized(at: i, to: target)
            }
        case .pan:
            guard let r = previous?.rect else { return }
            let dx = max(limit.minX - r.minX, min(limit.maxX - r.maxX, p.x - a.x))
            let dy = max(limit.minY - r.minY, min(limit.maxY - r.maxY, p.y - a.y))
            let moved = r.offsetBy(dx: dx, dy: dy)
            guard art?.rect != moved else { return }
            if !gesture.panned {
                self.gesture?.panned = true
                if editor == nil { bar.isHidden = true }
            }
            art?.rect = moved
        case .move:
            guard var moved = previous else { return }
            moved.moveSelection(dx: p.x - a.x, dy: p.y - a.y)
            art = moved
        case .corner, .endpoint, .bend, .label:
            guard let previous, var mark = previous.selected else { return }
            switch gesture.action {
            case .bend:
                let axis = LineRoute(mark).axis
                if axis != .y { mark.bend.width += constrained.x - a.x }
                if axis != .x { mark.bend.height += constrained.y - a.y }
            case .label:
                if a.distance(to: p) >= 2 {
                    let route = LineRoute(mark)
                    let origin = route.point(at: mark.labelFraction)
                    mark.labelFraction = route.fraction(
                        near: CGPoint(x: origin.x + p.x - a.x, y: origin.y + p.y - a.y))
                }
            case .corner(let i):
                let handle = mark.bounds.handles[i]
                let newPoint = previous.rect.clamp(CGPoint(x: handle.x + p.x - a.x, y: handle.y + p.y - a.y))
                let r = mark.bounds.resized(at: i, to: newPoint)
                if mark.tool.isMask ? !r.isEmpty : r.width >= 3 && r.height >= 3 {
                    mark.points = [r.origin, CGPoint(x: r.maxX, y: r.maxY)]
                }
            case .endpoint(let i):
                if a.distance(to: p) >= 2 {
                    let original = mark
                    setEnd(i, on: &mark, at: constrained, in: previous, shift: shift)
                    if mark.points[0].distance(to: mark.points[1]) < 5 { mark = original }
                }
            default: break
            }
            art?.replace(mark)
        case .draw:
            guard let previous else { return }
            if draft?.tool == .pen || draft?.isMosaicBrush == true {
                var end = constrained
                if shift, draft?.isMosaicBrush == true, let last = draft?.points.last {
                    let anchor = gesture.straightStart ?? last
                    self.gesture?.straightStart = anchor
                    if last != anchor { draft?.points.removeLast() }
                    end = constrained.snapped45(from: anchor, in: previous.rect)
                } else {
                    self.gesture?.straightStart = nil
                }
                if draft?.points.last != end { draft?.points.append(end) }
            } else if var arrow = draft, arrow.tool == .arrow {
                setEnd(1, on: &arrow, at: constrained, in: previous, shift: shift)
                draft = arrow
            } else {
                draft?.points = [a, constrained]
            }
        }
        switch gesture.action {
        case .frame, .pan, .resize:
            guard let art, oldCrop != art.rect else { return }
            editor?.updateDimensions()
            for panel in panels {
                panel.canvas.updateCrop(from: oldCrop, to: art.rect, action: gesture.action, in: self)
            }
            return
        default: break
        }
        if !panels.isEmpty && panels.allSatisfy({ $0.canvas.showPreview(gesture.action, in: self) }) { return }
        if let oldDamage, let newDamage = dragBounds(gesture.action) {
            let padding = max(12, 5 + 7 * (editor?.canvasUnit ?? 1))
            let dirty = oldDamage.union(newDamage).insetBy(dx: -padding, dy: -padding)
            for panel in panels {
                let frame = panel.canvas.viewport
                if frame.intersects(dirty) {
                    panel.canvas.setNeedsDisplay(dirty.offsetBy(dx: -frame.minX, dy: -frame.minY))
                }
            }
        } else {
            redraw()
        }
    }

    private func dragBounds(_ action: Gesture.Action) -> CGRect? {
        guard let art else { return nil }
        if let draft, draft.isMosaicBrush, let last = draft.points.last {
            let segment = CGRect(from: draft.points.dropLast().last ?? last, to: last)
            return segment.insetBy(dx: -draft.width / 2, dy: -draft.width / 2)
        }
        if let mask = draft ?? art.selected, mask.tool.isMask {
            var bounds = mask.bounds
            if mask.tool == .redact {
                for mark in art.marks where mark.tool == .mosaic && mark.bounds.intersects(mask.bounds) {
                    bounds = bounds.union(mark.bounds)
                }
            }
            return bounds
        }
        switch action {
        case .frame, .pan, .resize, .draw: return nil
        default: break
        }
        guard let mark = art.selected else { return nil }
        var bounds = mark.outerBounds
        for other in art.marks {
            if other.start?.id == mark.id || other.end?.id == mark.id {
                bounds = bounds.union(other.outerBounds)
            } else if changingEndpoint && other.acceptsConnections {
                let box = other.outerBounds
                if box.insetBy(dx: -16, dy: -16).contains(pointer)
                    || mark.start?.id == other.id || mark.end?.id == other.id
                {
                    bounds = bounds.union(box)
                }
            }
        }
        return bounds
    }

    private func setEnd(_ i: Int, on arrow: inout Mark, at p: CGPoint, in art: Artwork, shift: Bool) {
        let link = art.connection(near: p, excluding: i == 0 ? arrow.end?.id : arrow.start?.id)
        if i == 0 { arrow.start = link } else { arrow.end = link }
        let snap = shift && arrow.arrowStyle == .straight
        arrow.points[i] = art.resolve(link) ?? (snap ? p.snapped45(from: arrow.points[1 - i], in: art.rect) : p)
    }

    func up(at p: CGPoint, shift: Bool = false) {
        drag(to: p, shift: shift)
        guard let gesture else { return }
        self.gesture = nil
        if !gesture.isDragging {
            prepareSettledPreview()
            return
        }
        let before = gesture.original
        if let draft {
            self.draft = nil
            if draft.tool == .arrow
                && (gesture.origin.distance(to: p) < 3 || draft.points[0].distance(to: draft.points[1]) < 5)
                || draft.tool == .box && (draft.bounds.width < 2 || draft.bounds.height < 2)
                || draft.tool.isMask && draft.bounds.isEmpty
            {
                refresh()
                return
            }
            if draft.isMosaicBrush, var next = before {
                next.marks.append(draft)
                change(next)
            } else {
                put(draft)
            }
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
            if let before, before.rect != current.rect || before.marks != current.marks {
                past.append(before)
                future.removeAll()
            } else if case .move = gesture.action, current.selection == .all,
                p == gesture.origin, let hit = current.hit(p)
            {
                art?.selection = .mark(hit.id)
            }
        } else {
            art = before
        }
        refresh()
    }
}
