import AppKit

let art = NSImage(contentsOfFile: "Resources/Icon.jpg")!
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.imageInterpolation = .high
        let edge = CGFloat(pixels)
        let rect = NSRect(x: 0, y: 0, width: edge, height: edge).insetBy(dx: edge/10, dy: edge/10)
        let mask = NSBezierPath(roundedRect: rect, xRadius: edge*0.18, yRadius: edge*0.18)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -edge*0.014)
        shadow.shadowBlurRadius = edge*0.025
        shadow.shadowColor = .black.withAlphaComponent(0.35)
        shadow.set()
        mask.fill()
        NSGraphicsContext.restoreGraphicsState()
        mask.addClip()
        art.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "")
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/Kiri.iconset/\(name).png"))
    }
}
