import AppKit

@main struct Smoke {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        func check(_ image: CGImage, _ x: Int, _ y: Int, _ channel: Int) {
            let bitmap = NSBitmapImageRep(cgImage: image.convertedToSRGB())
            let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            let components = [color.redComponent, color.greenComponent, color.blueComponent]
            precondition(
                components[channel] > 0.85 && components[(channel + 1) % 3] < 0.25,
                "Unexpected pixel \(x) \(y) \(color)")
        }
        let ctx = CGContext(
            data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.blue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 500))
        ctx.setFillColor(NSColor.red.cgColor)
        ctx.fill(CGRect(x: 0, y: 500, width: 1600, height: 500))
        let screen = Display(
            rect: CGRect(x: -800, y: -50, width: 800, height: 500), scale: 2, image: ctx.makeImage()!)
        let other = Display(rect: CGRect(x: 0, y: 0, width: 800, height: 500), scale: 2, image: ctx.makeImage()!)
        let selection = CGRect(x: -300, y: 100, width: 200, height: 180)
        var art = Artwork(rect: selection)
        let crop = art.render([screen], window: nil)!
        precondition(crop.width == 400 && crop.height == 360)
        check(crop, 20, 10, 0)
        check(crop, 20, 300, 2)
        art.marks = [
            Mark(
                tool: .box, color: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), width: 5, fontSize: 24,
                points: [CGPoint(x: -280, y: 110), CGPoint(x: -160, y: 170)])
        ]
        let marked = art.render([screen], window: nil)!
        check(marked, 80, 20, 1)
        check(marked, 20, 10, 0)
        check(marked, 20, 300, 2)
        art.rect.size.width = 440
        let stitched = art.render([screen, other], window: nil)!
        precondition(stitched.width == 880)
        check(stitched, 640, 240, 0)
        check(stitched, 520, 240, 2)
        precondition(selection.flip(500).flip(500) == selection)
        precondition(
            selection.resized(at: 1, to: CGPoint(x: -120, y: 160))
                == CGRect(x: -300, y: 160, width: 200, height: 120))
        let s = Session([screen, other])
        s.select(selection)
        s.change(art)
        s.clear()
        precondition(s.art?.marks.count == 0)
        s.undo()
        precondition(s.art?.marks.count == 1)
        s.redo()
        precondition(s.art?.marks.count == 0)
        s.undo()
        s.undo()
        precondition(s.art?.rect == selection)
        let shortcutEvent = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control, .command], timestamp: 0, windowNumber: 0,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        precondition(Shortcut.from(shortcutEvent) == .standard)
        let permission = PermissionPanel()
        let overlay = Overlay(display: screen, session: s)
        s.panels = [overlay]
        s.select(CGRect(x: -705, y: 36, width: 620, height: 260))
        s.pick(.arrow)
        if CommandLine.arguments.contains("--preview") {
            for (name, view) in [("permission", permission.contentView!), ("overlay", overlay.canvas)] {
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: ".build/\(name).png"))
            }
        }
        print("Passed crop, placement, 2× export, stitched displays, resize, undo/redo, native views")
    }
}

extension CGImage {
    func convertedToSRGB() -> CGImage {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }
}
