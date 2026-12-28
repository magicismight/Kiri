import CoreGraphics

final class MaskRenderer {
    private let layers: [Display]
    private let crop: CGRect
    private let redactions: [CGRect]
    private var brushGrids: [Int: CGImage] = [:]

    init(_ art: Artwork, layers: [Display], draft: Mark? = nil, previous: MaskRenderer? = nil) {
        self.layers = layers
        crop = art.rect
        var masks = art.marks.compactMap { $0.tool == .redact ? $0.bounds : nil }
        if let draft, draft.tool == .redact, !draft.bounds.isEmpty { masks.append(draft.bounds) }
        redactions = masks
        if let previous, !previous.brushGrids.isEmpty, previous.crop == crop, previous.redactions == masks,
            previous.layers.elementsEqual(layers, by: { $0.image === $1.image && $0.rect == $1.rect })
        {
            brushGrids = previous.brushGrids
        }
    }

    // Anchor all strokes to the crop so extending or crossing a stroke keeps the same pixels.
    private func grid(for mark: Mark, in region: CGRect) -> CGImage? {
        if mark.isMosaicBrush, let image = brushGrids[mark.blockSize] { return image }
        let image = Mosaic.image(in: region, blockSize: mark.blockSize, layers: layers, redactions: redactions)
        if mark.isMosaicBrush { brushGrids[mark.blockSize] = image }
        return image
    }

    func draw(_ mark: Mark, in context: CGContext) {
        let region = mark.bounds.intersection(crop)
        guard !region.isEmpty, region.intersects(context.boundingBoxOfClipPath) else { return }
        // Cover every output pixel touched by a fractional edge, including on mixed-scale displays.
        func cover(_ rect: CGRect) -> CGRect {
            context.convertToUserSpace(context.convertToDeviceSpace(rect).integral)
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.setShouldAntialias(false)
        context.setFillColor(gray: 0, alpha: 1)
        if mark.isMosaicBrush {
            context.addPath(mark.brushPath)
            context.clip()
        }
        let sample = mark.isMosaicBrush ? crop : region
        guard mark.tool == .mosaic, let image = grid(for: mark, in: sample) else {
            context.fill(cover(region))
            return
        }

        let destination = cover(sample)
        context.interpolationQuality = .none
        context.saveGState()
        context.translateBy(x: destination.minX, y: destination.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: destination.size))
        context.restoreGState()
        for mask in redactions {
            let overlap = cover(mask).intersection(destination)
            if !overlap.isEmpty { context.fill(overlap) }
        }
    }
}

enum Mosaic {
    enum Mode: Sendable { case brush, rectangle }
    static let defaultBrushSize: CGFloat = 32
    static let brushSizes: [CGFloat] = [12, 20, 32, 48, 64, 96]
    static let defaultSize = 12
    static let sizes = [6, 8, 12, 16, 24, 32]

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    // Downsampling can mix adjacent pixels. Remove hidden source pixels before reducing an overlap.
    private static func patch(_ layer: Display, in part: CGRect, redactions: [CGRect]) -> CGImage? {
        let x = CGFloat(layer.image.width) / layer.rect.width
        let y = CGFloat(layer.image.height) / layer.rect.height
        func pixels(_ rect: CGRect) -> CGRect {
            CGRect(x: (rect.minX - layer.rect.minX) * x, y: (rect.minY - layer.rect.minY) * y,
                   width: rect.width * x, height: rect.height * y).integral
        }
        let area = pixels(part)
        guard let image = layer.image.cropping(to: area) else { return nil }
        let hidden = redactions.map(pixels).filter { $0.intersects(area) }
        guard !hidden.isEmpty else { return image }
        guard let source = bitmap(width: image.width, height: image.height) else { return nil }
        source.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        source.setFillColor(gray: 0, alpha: 1)
        for rect in hidden {
            source.fill(CGRect(x: rect.minX - area.minX, y: area.maxY - rect.maxY,
                               width: rect.width, height: rect.height))
        }
        return source.makeImage()
    }

    fileprivate static func image(
        in region: CGRect, blockSize: Int, layers: [Display], redactions: [CGRect]
    ) -> CGImage? {
        guard blockSize > 0 else { return nil }
        let columns = max(1, Int(region.width / CGFloat(blockSize)))
        let rows = max(1, Int(region.height / CGFloat(blockSize)))
        guard let grid = bitmap(width: columns, height: rows) else { return nil }
        func cells(_ rect: CGRect) -> CGRect {
            let x = CGFloat(columns) / region.width
            let y = CGFloat(rows) / region.height
            return CGRect(x: (rect.minX - region.minX) * x, y: (region.maxY - rect.maxY) * y,
                          width: rect.width * x, height: rect.height * y)
        }
        grid.setFillColor(gray: 0, alpha: 1)
        grid.fill(cells(region))
        grid.interpolationQuality = .medium
        for layer in layers {
            let part = region.intersection(layer.rect)
            guard !part.isEmpty else { continue }
            guard let image = patch(layer, in: part, redactions: redactions) else { return nil }
            grid.draw(image, in: cells(part))
        }
        return grid.makeImage()
    }
}
