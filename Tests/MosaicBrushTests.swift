import AppKit

extension Smoke {
    @MainActor static func exerciseMosaicBrush() throws {
        let rect = CGRect(x: 0, y: 0, width: 144, height: 96)
        let source = CGContext(
            data: nil, width: 144, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        source.setFillColor(gray: 1, alpha: 1)
        for x in stride(from: 0, to: 144, by: 2) {
            source.fill(CGRect(x: x, y: 0, width: 1, height: 96))
        }
        let screen = Display(rect: rect, scale: 1, image: source.makeImage()!)
        let s = Session([screen])
        defer { s.finish() }
        s.select(rect)
        s.pick(.mosaic)
        precondition(s.isPaintingMosaic && s.brushSize == Mosaic.defaultBrushSize)
        let menu = s.bar.styleMenu()!
        let values = menu.items.compactMap(\.submenu).flatMap(\.items)
        let size = values.first { ($0.representedObject as? Format) == .brushSize(20) }!
        size.menu!.performActionForItem(at: size.menu!.index(of: size))
        precondition(s.brushSize == 20 && s.width == 3 && s.blockSize == 12)
        let a = CGPoint(x: 24, y: 24)
        let b = CGPoint(x: 108, y: 24)
        let c = CGPoint(x: 108, y: 72)
        s.down(at: a)
        s.drag(to: b)
        s.drag(to: c)
        s.up(at: c)
        let line = s.art!.marks[0]
        precondition(line.isMosaicBrush && !line.hasCorners && line.points == [a, b, c])
        precondition(line.bounds == CGRect(x: 14, y: 14, width: 104, height: 68))
        precondition(s.isPaintingMosaic && s.art!.selection == nil && s.past.count == 1)
        let gap = CGPoint(x: 48, y: 60)
        precondition(!line.contains(gap) && line.contains(CGPoint(x: 49, y: 20)))
        s.down(at: gap)
        s.up(at: gap)
        let dot = s.art!.marks[1]
        precondition(dot.isMosaicBrush && dot.points == [gap] && dot.contains(gap))
        precondition(!dot.contains(CGPoint(x: 39, y: 51)))
        let rendered = s.art!.render([screen], window: nil)!
        let pixels = NSBitmapImageRep(cgImage: rendered.convertedToSRGB())
        func alpha(_ x: Int, _ y: Int) -> CGFloat { pixels.colorAt(x: x, y: y)!.alphaComponent }
        for x in 15...117 { precondition(alpha(x, 24) == 1) }
        for y in 24...81 { precondition(alpha(107, y) == 1) }
        precondition(alpha(47, 60) == 1 && alpha(39, 51) == 0 && alpha(77, 52) == 0 && alpha(13, 24) == 0)
        let fromCLI = try AgentCLI.render(screen.image, marks: [
            AgentMark(type: "mosaic", points: [[24,24], [108,24], [108,72]], width: 20),
            AgentMark(type: "mosaic", points: [[48,60], [48,60]], width: 20),
        ])
        precondition(PNG.encode(rendered)! == PNG.encode(fromCLI)!)
        source.setFillColor(gray: 1, alpha: 1)
        source.fill(rect)
        let white = source.makeImage()!
        let background = Display(rect: rect, scale: 1, image: white)
        let masks = MaskRenderer(Artwork(rect: rect), layers: [background])
        // Simulate a partially covered pixel at the edge of the horizontal stroke.
        let edge = CGContext(
            data: nil, width: 144, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        edge.setFillColor(gray: 1, alpha: 1)
        edge.fill(rect)
        edge.setFillColor(gray: 0.5, alpha: 1)
        edge.fill(CGRect(x: 0, y: line.bounds.minY, width: rect.width, height: 1))
        source.clip(to: rect, mask: edge.makeImage()!)
        masks.draw(line, in: source)
        precondition(source.makeImage()!.dataProvider!.data! as Data == white.dataProvider!.data! as Data)
        s.undo()
        precondition(s.isPaintingMosaic && s.art?.marks == [line])
        s.redo()
        precondition(s.isPaintingMosaic && s.art?.marks == [line, dot])
        s.down(at: CGPoint(x: 0, y: 72))
        s.drag(to: CGPoint(x: 36, y: 78), shift: true)
        s.up(at: CGPoint(x: 80, y: 82), shift: true)
        precondition(s.art!.marks.last!.points == [CGPoint(x: 0, y: 72), CGPoint(x: 80, y: 72)])
        s.undo()
        s.pick(.select)
        s.down(at: gap)
        s.up(at: CGPoint(x: 55, y: 64))
        precondition(s.art?.selected?.points == [CGPoint(x: 55, y: 64)])
        s.apply(.brushSize(48))
        precondition(s.art?.selected?.width == 48 && s.art?.selected?.blockSize == 12)
        s.pick(.mosaic)
        s.down(at: a)
        s.drag(to: b)
        let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        precondition(s.key(escape) && s.draft == nil && s.isPaintingMosaic && s.art?.marks.count == 2)
        precondition(s.key(escape) && s.tool == .select && !s.finished)
        print("Passed freehand mosaic strokes, dots, straight lines, independent brush sizing, CLI parity and undo")
    }
}
