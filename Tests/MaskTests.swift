import AppKit

extension Smoke {
    @MainActor static func exerciseMasks(_ left: Display, _ right: Display) throws {
        let session = Session([left, right])
        session.panels = [Overlay(display: left, session: session)]
        defer { session.finish() }
        func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            session.key(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
        }
        let crop = CGRect(x: -72, y: 160, width: 144, height: 144)
        session.select(crop)
        precondition(!press("b", 11, .command) && !press("m", 46, .command))
        precondition(press("b", 11) && session.tool == .redact)
        session.down(at: crop.origin)
        session.up(at: crop.origin)
        precondition(session.art!.marks.isEmpty && session.art?.rect == crop)
        let a = CGPoint(x: -57.25, y: 171.25)
        let b = CGPoint(x: -15.75, y: 191.75)
        session.down(at: b)
        session.drag(to: a)
        precondition(session.draft?.tool == .redact && !session.panels[0].canvas.wantsUpdateLayer)
        session.up(at: a)
        let solid = session.art!.marks.last!
        precondition(session.tool == .redact && session.art?.selection == nil)
        precondition(solid.bounds == CGRect(from: a, to: b) && !solid.acceptsConnections)
        let image = session.art!.render([left, right], window: nil)!
        let pixels = NSBitmapImageRep(cgImage: image.convertedToSRGB())
        for y in 21...64 {
            for x in 28...113 {
                let color = pixels.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                precondition(color.alphaComponent == 1)
                if (29...112).contains(x) && (22...63).contains(y) {
                    precondition(color.redComponent + color.greenComponent + color.blueComponent == 0)
                } else {
                    precondition(color.redComponent > 0.9)
                }
            }
        }
        let center = CGPoint(x: -30, y: 182)
        precondition(press("v", 9) && session.tool == .select)
        session.down(at: center)
        session.up(at: CGPoint(x: -25, y: 186))
        precondition(session.art!.selected!.bounds == solid.bounds.offsetBy(dx: 5, dy: 4))
        let handle = session.art!.selected!.bounds.insetBy(dx: -4, dy: -4).handles[8]
        session.down(at: handle)
        session.up(at: CGPoint(x: handle.x + 8, y: handle.y + 6))
        precondition(session.art!.selected!.bounds.size == CGSize(width: 49.5, height: 26.5))
        session.undo()
        session.undo()
        precondition(session.art?.selected == solid)
        precondition(press("m", 46) && session.tool == .mosaic)
        precondition(session.isPaintingMosaic)
        let choices = session.bar.styleMenu()!
        let rectangle = choices.items.firstIndex { ($0.representedObject as? Mosaic.Mode) == .rectangle }!
        choices.performActionForItem(at: rectangle)
        precondition(session.mosaicMode == .rectangle)
        session.down(at: crop.handles[8])
        session.up(at: crop.origin)
        precondition(session.tool == .mosaic && session.mosaicMode == .rectangle && session.art?.selection == nil)
        precondition(press("v", 9))
        session.down(at: center)
        session.up(at: center)
        let mosaic = session.art!.selected!
        precondition(mosaic.tool == .mosaic && mosaic.bounds == crop && mosaic.blockSize == 12)
        let style = session.bar.styleMenu()!.items[0].submenu!
        let index = style.items.firstIndex { ($0.representedObject as? Format) == .blockSize(24) }!
        style.performActionForItem(at: index)
        precondition(session.art?.selected?.blockSize == 24)
        session.undo()
        precondition(session.art?.selected == mosaic)
        session.redo()
        let before = session.art!.marks
        session.art?.selectAll()
        session.apply(.color(.orange))
        session.apply(.width(12))
        precondition(session.art!.marks == before)
        session.apply(.blockSize(8))
        precondition(session.art!.marks[0] == solid && session.art!.marks[1].blockSize == 8)
        session.deleteSelection()
        precondition(session.art!.marks.isEmpty)
        session.undo()

        let singleScale = Display(rect: CGRect(x: 0, y: -250, width: 1600, height: 1000), scale: 1, image: right.image)
        let joined = Artwork(rect: crop, marks: [mosaic]).render([left, singleScale], window: nil)!
        let sample = NSBitmapImageRep(cgImage: joined.convertedToSRGB())
        func color(_ x: Int, _ y: Int) -> NSColor { sample.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)! }
        precondition(color(20, 20).redComponent > 0.9 && color(20, 120).blueComponent > 0.9)
        precondition(color(200, 120).redComponent > 0.9 && color(200, 250).blueComponent > 0.9)
        try exerciseMaskOverlap()
        print("Passed blackout edges, mosaic orientation, overlap, shortcuts, resize, style and grouped edits")
    }

    @MainActor private static func exerciseMaskOverlap() throws {
        let area = CGRect(x: 0, y: 0, width: 96, height: 60)
        let hidden = CGRect(x: 35, y: 5, width: 17, height: 19)
        func source(_ ink: CGFloat) -> Display {
            let context = CGContext(
                data: nil, width: 96, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(area)
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 6, height: 60))
            context.setFillColor(gray: ink, alpha: 1)
            context.fill(hidden.flip(area.height))
            return Display(rect: area, scale: 1, image: context.makeImage()!)
        }
        let black = source(0)
        let white = source(1)
        let redact = try AgentMark(type: "redact", rect: [35, 5, 17, 19]).mark(in: area, index: 0)
        let mosaic = try AgentMark(type: "mosaic", rect: [0, 0, 96, 60]).mark(in: area, index: 1)
        let brush = try AgentMark(type: "mosaic", points: [[0,30],[96,30]], width: 68).mark(in: area, index: 1)
        for marks in [[redact, mosaic], [mosaic, redact], [redact, brush], [brush, redact]] {
            let art = Artwork(rect: area, marks: marks)
            let image = art.render([black], window: nil)!
            let changed = art.render([white], window: nil)!
            precondition(PNG.encode(image)! == PNG.encode(changed)!)
            let bitmap = NSBitmapImageRep(cgImage: image.convertedToSRGB())
            func red(_ x: Int, _ y: Int) -> CGFloat {
                bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.redComponent
            }
            precondition(red(0, 50) == red(11, 50) && (0.25...0.8).contains(red(0, 50)) && red(12, 50) > 0.9)
            precondition(red(35, 5) == 0 && red(51, 23) == 0 && red(35, 49) > 0.9)
        }
        let art = Artwork(rect: area, marks: [mosaic])
        precondition(PNG.encode(art.render([black], window: white)!) == PNG.encode(art.render([white], window: nil)!))
        let touching = try AgentMark(type: "redact", rect: [10, 0, 12.25, 60]).mark(in: area, index: 0)
        let adjacent = try AgentMark(type: "mosaic", rect: [22.25, 0, 40, 60]).mark(in: area, index: 1)
        let edge = Artwork(rect: area, marks: [touching, adjacent]).render([white], window: nil)!
        let shared = NSBitmapImageRep(cgImage: edge.convertedToSRGB()).colorAt(x: 22, y: 30)!
        precondition(shared.usingColorSpace(.sRGB)!.redComponent == 0 && shared.alphaComponent == 1)
    }
}
