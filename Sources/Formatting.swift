import AppKit

enum Format: Equatable {
    case color(NSColor)
    case width(CGFloat)
    case fontSize(CGFloat)
    case border(NSColor?)
    case borderWidth(CGFloat)
    case arrow(ArrowStyle)
    case arrowheads(Arrowheads)
    case pattern(LinePattern)
    case labelBackground(NSColor?)
}

extension Session {
    func apply(_ format: Format) {
        if var mark = art?.selected {
            switch format {
            case .color(let c): mark.color = c
            case .width(let value): mark.width = value
            case .fontSize(let size): mark.fontSize = size
            case .border(let c): mark.border = c
            case .borderWidth(let value):
                mark.width = value
                if mark.border == nil { mark.border = mark.color }
            case .arrow(let style):
                if mark.arrowStyle != style { mark.bend = .zero }
                mark.arrowStyle = style
            case .arrowheads(let ends): mark.arrowheads = ends
            case .pattern(let pattern): mark.pattern = pattern
            case .labelBackground(let c): mark.labelBackground = c
            }
            put(mark)
        } else {
            switch format {
            case .color(let c): color = c
            case .width(let value): width = value
            case .fontSize(let size): fontSize = size
            case .border(let c): border = c
            case .borderWidth(let value):
                borderWidth = value
                if border == nil { border = color }
            case .arrow(let style): arrowStyle = style
            case .arrowheads(let ends): arrowheads = ends
            case .pattern(let value): pattern = value
            case .labelBackground: return
            }
            bar.update()
        }
    }
}
