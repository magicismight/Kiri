import AppKit

enum Tool: CaseIterable {
    case select, box, arrow, line, pen, text, redact, mosaic

    var isMask: Bool { self == .redact || self == .mosaic }
    var isLine: Bool { self == .arrow || self == .line }
    var defaultArrowheads: Arrowheads { self == .arrow ? .end : .none }
    var supportsText: Bool { self == .text || isLine }
    var hasStroke: Bool { self == .box || isLine || self == .pen }
}

struct Mark: Equatable {
    let id = UUID()
    let tool: Tool
    var color: NSColor
    var width: CGFloat
    var fontSize: CGFloat
    var points: [CGPoint]
    var blockSize = Mosaic.defaultSize
    var mosaicMode = Mosaic.Mode.rectangle
    var text = ""
    var border: NSColor?
    var arrowStyle: ArrowStyle = .straight
    var start: Connection?
    var end: Connection?
    private(set) var customArrowheads: Arrowheads?
    var arrowheads: Arrowheads {
        get { customArrowheads ?? tool.defaultArrowheads }
        set { customArrowheads = newValue == tool.defaultArrowheads ? nil : newValue }
    }
    var pattern: LinePattern = .solid
    var bend: CGSize = .zero
    var labelFraction: CGFloat = 0.5
    var labelRect: CGRect = .null
    var labelBackground: NSColor?

    var acceptsConnections: Bool { tool == .box || tool == .text }
    var isMosaicBrush: Bool { tool == .mosaic && mosaicMode == .brush }
    var hasCorners: Bool { tool == .box || (tool.isMask && !isMosaicBrush) }
    var font: NSFont { .systemFont(ofSize: fontSize, weight: .semibold) }
    var bounds: CGRect {
        guard let a = points.first, let b = points.last else { return .null }
        if isMosaicBrush {
            let line = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            return line.insetBy(dx: -width / 2, dy: -width / 2)
        }
        switch tool {
        case .text:
            let size = (text as NSString).size(withAttributes: [.font: font])
            return CGRect(origin: a, size: CGSize(width: ceil(size.width), height: ceil(size.height))).insetBy(
                dx: -6, dy: -4)
        case .box, .redact, .mosaic: return CGRect(from: a, to: b)
        case .pen where points.count == 1: return CGRect(origin: a, size: .zero)
        case .pen: return path.bounds
        case .arrow, .line: return path.bounds.union(labelRect)
        case .select: return .null
        }
    }

    var path: NSBezierPath {
        guard let a = points.first, let b = points.last else { return NSBezierPath() }
        if isMosaicBrush { return NSBezierPath(cgPath: brushPath) }
        switch tool {
        case .box, .redact, .mosaic: return NSBezierPath(rect: CGRect(from: a, to: b))
        case .text: return NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        case .arrow, .line: return LineRoute(self).path(width: width, arrowheads: arrowheads)
        case .pen, .select:
            let stroke = NSBezierPath()
            stroke.move(to: a)
            for p in points.dropFirst() { stroke.line(to: p) }
            return stroke
        }
    }

    var brushPath: CGPath {
        if points.count == 1 { return CGPath(ellipseIn: bounds, transform: nil) }
        let line = CGMutablePath()
        line.addLines(between: points)
        return line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    // The whole path remains selectable, including the spaces between dashes.
    var strokePath: NSBezierPath {
        guard tool.isLine, pattern != .solid else { return path }
        return LineRoute(self).path(width: width, arrowheads: arrowheads, pattern: pattern)
    }

    var outerBounds: CGRect {
        if tool.isMask { return bounds }
        let margin = tool == .text && border == nil ? 0 : width / 2
        return bounds.insetBy(dx: -margin, dy: -margin)
    }

    func contains(_ point: CGPoint) -> Bool {
        if isMosaicBrush { return bounds.contains(point) && brushPath.contains(point) }
        if tool.isMask { return bounds.contains(point) }
        if tool.isLine && labelRect.contains(point) { return true }
        if tool == .text { return outerBounds.insetBy(dx: -2, dy: -2).contains(point) }
        guard let a = points.first else { return false }
        if a.distance(to: point) <= width / 2 + 4 { return true }
        let stroke = path
        guard stroke.bounds.insetBy(dx: -width / 2 - 4, dy: -width / 2 - 4).contains(point) else { return false }
        return stroke.cgPath.copy(strokingWithWidth: width + 8, lineCap: .round, lineJoin: .round, miterLimit: 1)
            .contains(point)
    }

    mutating func translate(dx x: CGFloat, dy y: CGFloat) {
        points = points.map { CGPoint(x: $0.x + x, y: $0.y + y) }
        if !labelRect.isNull { labelRect = labelRect.offsetBy(dx: x, dy: y) }
    }

    func draw(over masks: MaskRenderer, highlighted: Bool = false) {
        guard let a = points.first else { return }
        if tool.isMask {
            if let context = NSGraphicsContext.current?.cgContext { masks.draw(self, in: context) }
            return
        }
        if tool == .text {
            (text as NSString).draw(at: a, withAttributes: [.foregroundColor: color, .font: font])
            guard border != nil else { return }
        }
        let stroke = strokePath
        stroke.lineJoinStyle = .round
        stroke.lineCapStyle = .round
        let hasLabel = tool.isLine && !text.isEmpty
        let clip = hasLabel && labelBackground == nil ? NSGraphicsContext.current?.cgContext : nil
        if let clip {
            clip.saveGState()
            clip.addRect(clip.boundingBoxOfClipPath)
            clip.addRect(labelRect)
            clip.clip(using: .evenOdd)
        }
        if highlighted && (tool.isLine || tool == .pen) {
            NSColor.controlAccentColor.withAlphaComponent(0.32).setStroke()
            stroke.lineWidth = width + 7
            stroke.stroke()
        }
        (border ?? color).set()
        if tool == .pen && points.count == 1 {
            NSBezierPath(ovalIn: CGRect(x: a.x - width / 2, y: a.y - width / 2, width: width, height: width))
                .fill()
        }
        stroke.lineWidth = width
        stroke.stroke()
        clip?.restoreGState()
        if hasLabel { drawLineLabel() }
    }
}

struct Artwork: Sendable {
    enum Selection: Equatable {
        case mark(UUID)
        case all
    }

    var rect: CGRect
    var marks: [Mark] = []
    var selection: Selection?
    var selected: Mark? {
        guard case .mark(let id) = selection else { return nil }
        return marks.first { $0.id == id }
    }

    mutating func selectAll() {
        guard let first = marks.first else { return }
        selection = marks.count == 1 ? .mark(first.id) : .all
    }

    mutating func moveSelection(dx: CGFloat, dy: CGFloat) {
        guard let selection else { return }
        let bounds: CGRect
        switch selection {
        case .mark:
            guard let mark = selected else { return }
            bounds = mark.outerBounds
        case .all:
            bounds = marks.reduce(CGRect.null) { $0.union($1.outerBounds) }
        }
        // Clamp once for the whole selection so annotations keep their relative positions.
        let x = min(max(0, rect.maxX - bounds.maxX), max(min(0, rect.minX - bounds.minX), dx))
        let y = min(max(0, rect.maxY - bounds.maxY), max(min(0, rect.minY - bounds.minY), dy))
        guard x != 0 || y != 0 else { return }
        if var mark = selected {
            mark.translate(dx: x, dy: y)
            mark.start = nil
            mark.end = nil
            replace(mark)
        } else {
            for i in marks.indices { marks[i].translate(dx: x, dy: y) }
        }
    }

    func hit(_ p: CGPoint) -> Mark? {
        guard rect.contains(p) else { return nil }
        // A surrounding rectangle should not swallow clicks on the marks inside it.
        return marks.last { $0.contains(p) } ?? marks.last { $0.tool == .box && $0.bounds.contains(p) }
    }

    func connection(near p: CGPoint, excluding id: UUID?) -> Connection? {
        for mark in marks.reversed() where mark.acceptsConnections && mark.id != id {
            let r = mark.outerBounds
            guard r.insetBy(dx: -14, dy: -14).contains(p) else { continue }
            for side in Side.allCases where side.point(on: r).distance(to: p) <= 12 {
                return Connection(id: mark.id, side: side)
            }
        }
        return nil
    }

    func resolve(_ connection: Connection?) -> CGPoint? {
        guard let connection, let mark = marks.first(where: { $0.id == connection.id && $0.acceptsConnections })
        else { return nil }
        return connection.side.point(on: mark.outerBounds)
    }

    mutating func replace(_ updated: Mark) {
        var mark = updated
        if mark.tool.isLine { mark.layoutLabel(in: rect) }
        if let i = marks.firstIndex(where: { $0.id == mark.id }) { marks[i] = mark } else { marks.append(mark) }
        selection = .mark(mark.id)
        if mark.acceptsConnections {
            let bounds = mark.outerBounds
            for i in marks.indices where marks[i].start?.id == mark.id || marks[i].end?.id == mark.id {
                if let link = marks[i].start, link.id == mark.id {
                    marks[i].points[0] = link.side.point(on: bounds)
                }
                if let link = marks[i].end, link.id == mark.id { marks[i].points[1] = link.side.point(on: bounds) }
                marks[i].layoutLabel(in: rect)
            }
        }
    }

    mutating func deleteSelection() {
        defer { selection = nil }
        if selection == .all {
            marks.removeAll()
            return
        }
        guard case .mark(let id) = selection else { return }
        marks.removeAll { $0.id == id }
        for i in marks.indices where marks[i].start?.id == id || marks[i].end?.id == id {
            if marks[i].start?.id == id { marks[i].start = nil }
            if marks[i].end?.id == id { marks[i].end = nil }
            marks[i].layoutLabel(in: rect)
        }
    }

    func scale(on displays: [Display]) -> CGFloat {
        displays.filter { $0.rect.intersects(rect) }.map(\.scale).max() ?? 1
    }

    func render(_ displays: [Display], window: Display?) -> CGImage? {
        let scale = window?.scale ?? scale(on: displays)
        let width = Int((rect.width * scale).rounded())
        let height = Int((rect.height * scale).rounded())
        guard width > 0, height > 0, width * height <= 128_000_000 else { return nil }
        let layers = window.map { [$0] } ?? displays
        if let source = layers.first(where: { $0.rect.contains(rect) && $0.scale == scale }),
            marks.isEmpty, source.image.width == Int((source.rect.width * scale).rounded()),
            source.image.height == Int((source.rect.height * scale).rounded())
        {
            return source.image.cropping(
                to: CGRect(
                    x: ((rect.minX - source.rect.minX) * scale).rounded(),
                    y: ((rect.minY - source.rect.minY) * scale).rounded(),
                    width: CGFloat(width), height: CGFloat(height)))
        }
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        for layer in layers where layer.rect.intersects(rect) { layer.draw() }
        let masks = MaskRenderer(self, layers: layers)
        for mark in marks { mark.draw(over: masks) }
        return ctx.makeImage()
    }
}
