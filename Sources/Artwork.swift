import AppKit

enum Tool: String, CaseIterable {
    case select = "crop"
    case box = "rectangle"
    case arrow = "arrow.up.right"
    case pen = "pencil.tip"
    case text = "textformat"
    var hint: String {
        switch self {
        case .select: "移动或重新框选 · V"
        case .box: "矩形 · R"
        case .arrow: "箭头 · A"
        case .pen: "手绘 · P"
        case .text: "文字 · T"
        }
    }
}

struct Mark {
    let tool: Tool
    let color: NSColor
    let width: CGFloat
    let fontSize: CGFloat
    var points: [CGPoint]
    var text = ""

    @MainActor func draw() {
        guard let a = points.first, let b = points.last else { return }
        color.set()
        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.lineWidth = width
        switch tool {
        case .box: path.appendRect(CGRect(from: a, to: b))
        case .arrow:
            let length = hypot(b.y - a.y, b.x - a.x)
            guard length > 0 else { return }
            let angle = atan2(b.y - a.y, b.x - a.x)
            let head = min(length * 0.6, max(12, width * 4.5))
            path.move(to: a)
            path.line(to: b)
            for delta in [-0.5, 0.5] {
                path.move(to: b)
                path.line(to: CGPoint(x: b.x - head * cos(angle + delta), y: b.y - head * sin(angle + delta)))
            }
        case .pen:
            if points.count == 1 {
                NSBezierPath(ovalIn: CGRect(x: a.x - width / 2, y: a.y - width / 2, width: width, height: width))
                    .fill()
            }
            path.move(to: a)
            for p in points.dropFirst() { path.line(to: p) }
        case .text:
            (text as NSString).draw(
                at: a,
                withAttributes: [
                    .foregroundColor: color, .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                ])
        case .select: break
        }
        path.stroke()
    }
}

struct Artwork {
    var rect: CGRect
    var marks: [Mark] = []

    func scale(on displays: [Display]) -> CGFloat {
        displays.filter { $0.rect.intersects(rect) }.map(\.scale).max() ?? 1
    }

    @MainActor func render(_ displays: [Display], window: Display?) -> CGImage? {
        let scale = scale(on: displays)
        let width = Int(rect.width * scale)
        let height = Int(rect.height * scale)
        guard width > 0, height > 0, width * height <= 128_000_000 else { return nil }
        let layers = window.map { [$0] } ?? displays
        if let source = layers.first(where: { $0.rect.contains(rect) && $0.scale == scale }),
            marks.isEmpty, source.image.width == Int(source.rect.width * scale),
            source.image.height == Int(source.rect.height * scale)
        {
            return source.image.cropping(
                to: CGRect(
                    x: (rect.minX - source.rect.minX) * scale, y: (rect.minY - source.rect.minY) * scale,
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
        for mark in marks { mark.draw() }
        return ctx.makeImage()
    }
}
