import AppKit

enum Format: Equatable {
    case color(NSColor)
    case width(CGFloat)
    case blockSize(Int)
    case brushSize(CGFloat)
    case fontSize(CGFloat)
    case border(NSColor?)
    case borderWidth(CGFloat)
    case arrow(ArrowStyle)
    case arrowheads(Arrowheads)
    case pattern(LinePattern)
    case labelBackground(NSColor?)
}

private extension Mark {
    mutating func apply(_ format: Format) {
        switch format {
        case .color(let c): color = c
        case .width(let value): width = value
        case .blockSize(let size): blockSize = size
        case .brushSize(let size): width = size
        case .fontSize(let size): fontSize = size
        case .border(let c): border = c
        case .borderWidth(let value):
            width = value
            if border == nil { border = color }
        case .arrow(let style):
            if arrowStyle != style { bend = .zero }
            arrowStyle = style
        case .arrowheads(let ends): arrowheads = ends
        case .pattern(let value): pattern = value
        case .labelBackground(let c): labelBackground = c
        }
    }
}

extension Session {
    func apply(_ format: Format) {
        if var next = art, let selection = next.selection {
            for i in next.marks.indices {
                var mark = next.marks[i]
                guard selection == .all || selection == .mark(mark.id) else { continue }
                if case .blockSize = format {
                    guard mark.tool == .mosaic else { continue }
                } else if case .brushSize = format {
                    guard mark.isMosaicBrush else { continue }
                } else if mark.tool.isMask {
                    continue
                } else if selection == .all {
                    switch format {
                    case .color: break
                    case .width where mark.tool.hasStroke: break
                    case .fontSize where mark.tool.supportsText: break
                    default: continue
                    }
                }
                mark.apply(format)
                if mark != next.marks[i] { next.replace(mark) }
            }
            next.selection = selection
            if next.marks != art?.marks { change(next) }
        } else {
            switch format {
            case .color(let c): color = c
            case .width(let value): width = value
            case .blockSize(let size): blockSize = size
            case .brushSize(let size):
                brushSize = size
                redraw()
            case .fontSize(let size): fontSize = size
            case .border(let c): border = c
            case .borderWidth(let value):
                borderWidth = value
                if border == nil { border = color }
            case .arrow(let style): arrowStyle = style
            case .arrowheads(let ends):
                arrowheads = ends
                if tool.isLine { tool = ends.tool }
            case .pattern(let value): pattern = value
            case .labelBackground: return
            }
            bar.update()
        }
    }
}
