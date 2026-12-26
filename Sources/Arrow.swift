import AppKit

enum Side: CaseIterable {
    case top, right, bottom, left

    var horizontal: Bool { self == .left || self == .right }

    func point(on rect: CGRect, outset: CGFloat = 0) -> CGPoint {
        switch self {
        case .top: CGPoint(x: rect.midX, y: rect.minY - outset)
        case .right: CGPoint(x: rect.maxX + outset, y: rect.midY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY + outset)
        case .left: CGPoint(x: rect.minX - outset, y: rect.midY)
        }
    }
}

struct Connection: Equatable {
    let id: UUID
    let side: Side
}

enum LinePattern: String, CaseIterable {
    case solid, dashed, dotted
    case dashDot = "dash-dot"

    func lengths(width: CGFloat) -> [CGFloat] {
        // Round caps lengthen each segment by one stroke width.
        let unit = max(1.5, width)
        let dot: CGFloat = 0.01
        switch self {
        case .solid: return []
        case .dashed: return [3.5 * unit, 2.5 * unit]
        case .dotted: return [dot, 2.5 * unit]
        case .dashDot: return [3.5 * unit, 2.5 * unit, dot, 2.5 * unit]
        }
    }
}

enum Arrowheads: String, CaseIterable {
    case none, start, end, both

    var symbol: String {
        switch self {
        case .none: "minus"
        case .start: "arrow.left"
        case .end: "arrow.right"
        case .both: "arrow.left.and.right"
        }
    }
}

enum ArrowStyle: String, CaseIterable {
    case straight = "Straight"
    case elbow = "Elbow"
    case curve = "Curve"

    var symbol: String {
        switch self {
        case .straight: "arrow.right"
        case .elbow: "arrow.turn.down.right"
        case .curve: "arrow.turn.up.right"
        }
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(p.x - x, p.y - y) }

    func snapped45(from origin: CGPoint, in rect: CGRect) -> CGPoint {
        let dx = x - origin.x
        let dy = y - origin.y
        let slope = tan(CGFloat.pi / 8)
        if abs(dy) <= abs(dx) * slope { return CGPoint(x: x, y: origin.y) }
        if abs(dx) <= abs(dy) * slope { return CGPoint(x: origin.x, y: y) }
        let d = min(
            (abs(dx) + abs(dy)) / 2, dx > 0 ? rect.maxX - origin.x : origin.x - rect.minX,
            dy > 0 ? rect.maxY - origin.y : origin.y - rect.minY)
        return CGPoint(x: origin.x + (dx > 0 ? d : -d), y: origin.y + (dy > 0 ? d : -d))
    }
}

// Keep a single shaft geometry for rendering, pointer hits, controls and labels.
// Arrowheads aren't part of the distance along a line.
struct LineRoute {
    enum Axis { case x, y, both }
    let shaft = NSBezierPath()
    var handle: CGPoint?
    var axis: Axis = .both
    private var afterStart: CGPoint
    private var beforeTip: CGPoint
    private let a: CGPoint
    private let b: CGPoint

    init(_ mark: Mark) {
        a = mark.points[0]
        b = mark.points.last ?? a
        afterStart = b
        beforeTip = a
        shaft.move(to: a)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let start = mark.start?.side
        let end = mark.end?.side
        let horizontal = start?.horizontal ?? end?.horizontal ?? (abs(dx) >= abs(dy))
        let first = start ?? (horizontal ? (dx >= 0 ? .right : .left) : (dy >= 0 ? .bottom : .top))
        let last = end ?? (horizontal ? (dx >= 0 ? .left : .right) : (dy >= 0 ? .top : .bottom))
        let reach = min(120, max(20, a.distance(to: b) * 0.42))
        var u = first.point(on: CGRect(origin: a, size: .zero), outset: reach)
        var v = last.point(on: CGRect(origin: b, size: .zero), outset: reach)
        let bend = mark.bend
        switch mark.arrowStyle {
        case .straight: shaft.line(to: b)
        case .curve:
            // The two controls together have weight 3/4 at t = 1/2.
            u.x += bend.width * 4 / 3
            u.y += bend.height * 4 / 3
            v.x += bend.width * 4 / 3
            v.y += bend.height * 4 / 3
            handle = CGPoint(x: (a.x + b.x + 3 * (u.x + v.x)) / 8, y: (a.y + b.y + 3 * (u.y + v.y)) / 8)
            shaft.curve(to: b, controlPoint1: u, controlPoint2: v)
            if u != a { afterStart = u }
            if v != b { beforeTip = v }
        case .elbow:
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            var corners: [CGPoint]
            if first.horizontal != last.horizontal {
                let h = CGPoint(
                    x: (horizontal ? b.x : a.x) + bend.width, y: (horizontal ? a.y : b.y) + bend.height)
                handle = h
                corners =
                    horizontal
                    ? [CGPoint(x: h.x, y: a.y), h, CGPoint(x: b.x, y: h.y)]
                    : [CGPoint(x: a.x, y: h.y), h, CGPoint(x: h.x, y: b.y)]
            } else if bend.width != 0 || (bend.height == 0 && ((horizontal && abs(dy) >= 1) || abs(dx) < 1)) {
                axis = .x
                let x = (first == last ? (first == .left ? min(u.x, v.x) : max(u.x, v.x)) : mid.x) + bend.width
                handle = CGPoint(x: x, y: mid.y)
                corners = [CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y)]
            } else {
                axis = .y
                let y = (first == last ? (first == .top ? min(u.y, v.y) : max(u.y, v.y)) : mid.y) + bend.height
                handle = CGPoint(x: mid.x, y: y)
                corners = [CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y)]
            }
            for p in corners where p != beforeTip && p != b {
                if beforeTip == a { afterStart = p }
                shaft.line(to: p)
                beforeTip = p
            }
            shaft.line(to: b)
        }
    }

    func path(width: CGFloat, arrowheads: Arrowheads, pattern: LinePattern = .solid) -> NSBezierPath {
        let length = a.distance(to: b)
        guard length > 0 else { return shaft }
        let path: NSBezierPath
        if pattern == .solid {
            guard arrowheads != .none else { return shaft }
            path = shaft.copy() as! NSBezierPath
        } else {
            let dashes = shaft.cgPath.copy(dashingWithPhase: 0, lengths: pattern.lengths(width: width))
            path = NSBezierPath(cgPath: dashes)
        }
        // Add the heads after dashing so both ends always have a solid outline.
        func head(at tip: CGPoint, from p: CGPoint) {
            let angle = atan2(tip.y - p.y, tip.x - p.x)
            let size = min(length * (arrowheads == .both ? 0.4 : 0.6), max(12, width * 4.5))
            for delta in [-0.5, 0.5] {
                path.move(to: tip)
                path.line(to: CGPoint(x: tip.x - size * cos(angle + delta), y: tip.y - size * sin(angle + delta)))
            }
        }
        if arrowheads == .start || arrowheads == .both { head(at: a, from: afterStart) }
        if arrowheads == .end || arrowheads == .both { head(at: b, from: beforeTip) }
        return path
    }

    private var vertices: [CGPoint] {
        let flat = shaft.flattened
        var buffer = [CGPoint](repeating: .zero, count: 3)
        return (0..<flat.elementCount).map { i in
            _ = flat.element(at: i, associatedPoints: &buffer)
            return buffer[0]
        }
    }

    func point(at fraction: CGFloat, inset: CGFloat = 0) -> CGPoint {
        let v = vertices
        let segments = zip(v, v.dropFirst())
        let total = segments.reduce(CGFloat.zero) { $0 + $1.0.distance(to: $1.1) }
        let margin = min(total / 2, inset)
        var remaining = min(total - margin, max(margin, total * fraction))
        for (p, q) in segments {
            let length = p.distance(to: q)
            if remaining <= length && length > 0 {
                let t = remaining / length
                return CGPoint(x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y))
            }
            remaining -= length
        }
        return b
    }

    func fraction(near point: CGPoint) -> CGFloat {
        let v = vertices
        var bestDistance = CGFloat.infinity
        var position: CGFloat = 0
        var length: CGFloat = 0
        for (p, q) in zip(v, v.dropFirst()) {
            let dx = q.x - p.x
            let dy = q.y - p.y
            let segment = hypot(dx, dy)
            guard segment > 0 else { continue }
            let t = min(1, max(0, ((point.x - p.x) * dx + (point.y - p.y) * dy) / (segment * segment)))
            let distance = point.distance(to: CGPoint(x: p.x + t * dx, y: p.y + t * dy))
            if distance < bestDistance {
                bestDistance = distance
                position = length + t * segment
            }
            length += segment
        }
        guard length > 0 else { return 0.5 }
        let margin = min(0.5, 18 / length)
        return min(1 - margin, max(margin, position / length))
    }
}

extension Mark {
    // Resolve once per edit. Hover, selection and export share the same placement.
    mutating func layoutLabel(in canvas: CGRect) {
        guard !text.isEmpty else {
            labelRect = .null
            labelBackground = nil
            return
        }
        let size = (text as NSString).size(withAttributes: [.font: font])
        let w = ceil(size.width) + 12
        let h = ceil(size.height) + 6
        let route = LineRoute(self)
        let clearance = arrowheads == .none ? 6 : max(12, width * 4.5)
        let extent = route.shaft.bounds.width < 1 ? h : hypot(w, h)
        let center = route.point(at: labelFraction, inset: extent / 2 + clearance)
        var r = CGRect(x: round(center.x - w / 2), y: round(center.y - h / 2), width: w, height: h)
        r.origin.x = max(canvas.minX, min(canvas.maxX - w, r.minX))
        // On short lines leave both endpoints visible and available for dragging.
        if points.contains(where: { r.insetBy(dx: -7, dy: -7).contains($0) }) {
            let path = route.shaft.bounds
            let above = floor(path.minY - h - width / 2 - 5)
            r.origin.y = above >= canvas.minY ? above : ceil(path.maxY + width / 2 + 5)
        }
        r.origin.y = max(canvas.minY, min(canvas.maxY - h, r.minY))
        labelRect = r
    }

    var bendControl: CGPoint? {
        guard tool == .arrow, arrowStyle != .straight else { return nil }
        let route = LineRoute(self)
        guard let h = route.handle else { return nil }
        guard !text.isEmpty else { return h }
        let label = labelRect.insetBy(dx: -10, dy: -10)
        if !label.contains(h) { return h }
        // Prefer keeping the handle on the movable part of the elbow.
        let a = points[0]
        let b = points[1]
        switch route.axis {
        case .x:
            if label.minY >= min(a.y, b.y) { return CGPoint(x: h.x, y: label.minY) }
            if label.maxY <= max(a.y, b.y) { return CGPoint(x: h.x, y: label.maxY) }
        case .y:
            if label.minX >= min(a.x, b.x) { return CGPoint(x: label.minX, y: h.y) }
            if label.maxX <= max(a.x, b.x) { return CGPoint(x: label.maxX, y: h.y) }
        case .both: break
        }
        for t in [0.4, 0.6, 0.3, 0.7, 0.2, 0.8] {
            let p = route.point(at: t)
            if !label.contains(p) && p.distance(to: a) > 14 && p.distance(to: b) > 14 { return p }
        }
        return CGPoint(x: label.midX, y: label.minY)
    }

    func hitsBend(_ p: CGPoint, radius: CGFloat = 8) -> Bool {
        guard let handle = bendControl, !labelRect.contains(p) else { return false }
        if handle.distance(to: p) <= radius { return true }
        guard arrowStyle == .elbow else { return false }
        let route = LineRoute(self)
        guard let h = route.handle else { return false }
        let a = points[0]
        let b = points[1]
        let tolerance = width / 2 + 4
        switch route.axis {
        case .x: return abs(h.x - p.x) <= tolerance && (min(a.y, b.y)...max(a.y, b.y)).contains(p.y)
        case .y: return abs(h.y - p.y) <= tolerance && (min(a.x, b.x)...max(a.x, b.x)).contains(p.x)
        case .both: return false
        }
    }

    @MainActor func drawLineLabel() {
        let r = labelRect
        var foreground = color
        if let background = labelBackground {
            background.setFill()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            if background == color {
                let rgb = background.usingColorSpace(.sRGB) ?? .black
                let brightness = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
                foreground = brightness > 0.53 ? .black : .white
            }
        }
        (text as NSString).draw(
            at: CGPoint(x: r.minX + 6, y: r.minY + 3), withAttributes: [.font: font, .foregroundColor: foreground])
    }
}
