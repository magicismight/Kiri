import AppKit

extension Artwork {
    @MainActor init(canvas: CGRect, marks: [AgentMark]) throws {
        self.init(rect: canvas)
        for (index, item) in marks.enumerated() {
            replace(try item.mark(in: canvas, index: index))
        }
        selection = nil
    }
}

// All geometry is local to the output PNG, independent of the display scale.
struct AgentMark: Codable, Sendable {
    let type: String
    var id: String?
    var rect, from, to, at: [CGFloat]?
    var points: [[CGFloat]]?
    var text, style, pattern, arrowheads, color, background, border: String?
    var width, size: CGFloat?
    var blockSize: Int?

    static func parse(_ data: Data) throws -> [AgentMark] {
        guard data.count <= 1_048_576,
            let marks = try? JSONDecoder().decode([Self].self, from: data),
            marks.count <= 512
        else {
            throw AgentError(
                "invalid_marks", "Expected a JSON array of up to 512 marks (1 MiB max). See kiri help marks.")
        }
        return marks
    }

    @MainActor func mark(in canvas: CGRect, index: Int) throws -> Mark {
        func invalid(_ reason: String) -> AgentError {
            AgentError("invalid_marks", "marks[\(index)]: \(reason)")
        }
        func point(_ value: [CGFloat]?) throws -> CGPoint {
            guard let v = value, v.count == 2,
                (0...canvas.width).contains(v[0]), (0...canvas.height).contains(v[1])
            else {
                throw invalid("Expected [x,y] within the output image.")
            }
            return CGPoint(x: v[0], y: v[1])
        }
        func paint(_ value: String) throws -> NSColor {
            switch value.lowercased() {
            case "red": return .systemRed
            case "orange": return .systemOrange
            case "yellow": return .systemYellow
            case "green": return .systemGreen
            case "blue": return .systemBlue
            case "purple": return .systemPurple
            case "white": return .white
            case "black": return .black
            default:
                guard value.count == 7, value.first == "#", value.dropFirst().allSatisfy(\.isHexDigit),
                    let rgb = UInt32(value.dropFirst(), radix: 16)
                else {
                    throw invalid("Expected a color name or #RRGGBB.")
                }
                return NSColor(
                    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
            }
        }

        let thickness = width ?? 3
        let fontSize = size ?? 20
        guard (0.5...128).contains(thickness), (4...512).contains(fontSize),
            (text?.count ?? 0) <= 2048
        else { throw invalid("Width must be 0.5–128, size 4–512 and text at most 2048 characters.") }
        let tint = try paint(color ?? "red")
        func make(_ tool: Tool, _ points: [CGPoint]) -> Mark {
            Mark(tool: tool, color: tint, width: thickness, fontSize: fontSize, points: points)
        }
        switch type {
        case "rect", "redact", "mosaic":
            var mask: Mark
            if type == "mosaic", let points {
                guard rect == nil, color == nil, size == nil, (1...8192).contains(points.count) else {
                    throw invalid("Use 1–8192 points for a mosaic brush. Omit rect, color and size.")
                }
                var stroke: [CGPoint] = []
                for pair in points {
                    let p = try point(pair)
                    if stroke.last != p { stroke.append(p) }
                }
                mask = make(.mosaic, stroke)
                mask.mosaicMode = .brush
                mask.width = width ?? Mosaic.defaultBrushSize
            } else {
                guard let r = rect, r.count == 4, r[2] > 0, r[3] > 0 else {
                    throw invalid("Expected rect [x,y,width,height].")
                }
                let corners = try [point([r[0], r[1]]), point([r[0] + r[2], r[1] + r[3]])]
                if type == "rect" { return make(.box, corners) }
                guard color == nil, width == nil, size == nil, !CGRect(from: corners[0], to: corners[1]).isEmpty else {
                    throw invalid("Use a nonempty rect without color, width or size for a mask.")
                }
                mask = make(type == "redact" ? .redact : .mosaic, corners)
            }
            if let blockSize {
                guard type == "mosaic", Mosaic.sizes.contains(blockSize) else {
                    throw invalid("Only mosaic accepts blockSize. Choose from \(Mosaic.sizes).")
                }
                mask.blockSize = blockSize
            }
            return mask
        case "arrow", "line":
            let a = try point(from)
            let b = try point(to)
            guard a != b else { throw invalid("Use two different endpoints.") }
            var result = make(.arrow, [a, b])
            result.arrowheads = type == "arrow" ? .end : .none
            if let arrowheads {
                guard let ends = Arrowheads(rawValue: arrowheads) else {
                    throw invalid("Expected arrowheads to be none, start, end or both.")
                }
                result.arrowheads = ends
            }
            if let pattern {
                guard let value = LinePattern(rawValue: pattern) else {
                    throw invalid("Expected pattern to be solid, dashed, dotted or dash-dot.")
                }
                result.pattern = value
            }
            result.text = text ?? ""
            if let background { result.labelBackground = try paint(background) }
            if let style {
                guard let value = ArrowStyle.allCases.first(where: { $0.rawValue.lowercased() == style }) else {
                    throw invalid("Expected straight, elbow or curve.")
                }
                result.arrowStyle = value
            }
            return result
        case "text":
            guard let text, !text.isEmpty else { throw invalid("Text is required.") }
            var result = try make(.text, [point(at)])
            result.text = text
            if let border { result.border = try paint(border) }
            return result
        case "pen":
            guard let points, (2...8192).contains(points.count) else {
                throw invalid("Expected 2–8192 pen points.")
            }
            return try make(.pen, points.map { try point($0) })
        default: throw invalid("Unknown mark type. Run kiri help marks.")
        }
    }
}
