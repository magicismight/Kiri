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

enum ArrowStyle: String, CaseIterable {
    case straight = "直线"
    case elbow = "折线"
    case curve = "曲线"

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
}

extension Mark {
    // Use the same shaft and tip for drawing, picking, and export.
    func arrowPath(from a: CGPoint, to b: CGPoint) -> NSBezierPath {
        let path = NSBezierPath()
        let length = a.distance(to: b)
        guard length > 0 else { return path }
        path.move(to: a)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let horizontal = start?.side.horizontal ?? end?.side.horizontal ?? (abs(dx) >= abs(dy))
        let first = start?.side ?? (horizontal ? (dx >= 0 ? .right : .left) : (dy >= 0 ? .bottom : .top))
        let last = end?.side ?? (horizontal ? (dx >= 0 ? .left : .right) : (dy >= 0 ? .top : .bottom))
        let reach = min(120, max(20, length * 0.42))
        let u = first.point(on: CGRect(origin: a, size: .zero), outset: reach)
        let v = last.point(on: CGRect(origin: b, size: .zero), outset: reach)
        var beforeTip = a
        switch arrowStyle {
        case .straight: path.line(to: b)
        case .curve:
            path.curve(to: b, controlPoint1: u, controlPoint2: v)
            beforeTip = v
        case .elbow:
            var corners: [CGPoint]
            if first.horizontal != last.horizontal {
                corners = [horizontal ? CGPoint(x: b.x, y: a.y) : CGPoint(x: a.x, y: b.y)]
            } else if horizontal {
                var x = (a.x + b.x) / 2
                if first == last { x = first == .left ? min(u.x, v.x) : max(u.x, v.x) }
                corners = [CGPoint(x: x, y: a.y), CGPoint(x: x, y: b.y)]
            } else {
                var y = (a.y + b.y) / 2
                if first == last { y = first == .top ? min(u.y, v.y) : max(u.y, v.y) }
                corners = [CGPoint(x: a.x, y: y), CGPoint(x: b.x, y: y)]
            }
            for p in corners where p != beforeTip && p != b {
                path.line(to: p)
                beforeTip = p
            }
            path.line(to: b)
        }
        let angle = atan2(b.y - beforeTip.y, b.x - beforeTip.x)
        let head = min(length * 0.6, max(12, width * 4.5))
        for delta in [-0.5, 0.5] {
            path.move(to: b)
            path.line(to: CGPoint(x: b.x - head * cos(angle + delta), y: b.y - head * sin(angle + delta)))
        }
        return path
    }
}
