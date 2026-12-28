import AppKit

@MainActor final class DragPreview {
    let framing: Bool
    private let screen: CGRect
    private let shape = CAShapeLayer()
    private let handles = CAShapeLayer()
    private let shades = (0..<4).map { _ in CALayer() }
    private let badge = CATextLayer()
    private var ports: [UUID] = []
    private var endpoint: Connection?

    init(layer: CALayer, screen: CGRect, framing: Bool) {
        self.framing = framing
        self.screen = screen
        let scale = layer.contentsScale
        if framing {
            for shade in shades {
                shade.backgroundColor = NSColor.black.withAlphaComponent(0.43).cgColor
                layer.addSublayer(shade)
            }
            shape.borderWidth = 1.5
            shape.borderColor = NSColor.controlAccentColor.cgColor
            handles.contentsScale = scale
            handles.strokeColor = shape.borderColor
            handles.fillColor = NSColor.white.cgColor
            badge.contentsScale = scale
            badge.backgroundColor = NSColor(white: 0.09, alpha: 0.9).cgColor
            badge.cornerRadius = 8
            badge.alignmentMode = .center
            badge.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            badge.fontSize = 13
            badge.foregroundColor = NSColor.white.cgColor
            layer.addSublayer(badge)
        }
        shape.frame = layer.bounds
        shape.contentsScale = scale
        shape.fillColor = nil
        shape.lineJoin = .round
        shape.lineCap = .round
        shape.strokeColor = NSColor.controlAccentColor.cgColor
        shape.lineWidth = 1.5
        layer.addSublayer(shape)
        if framing { layer.addSublayer(handles) }
    }

    private func highlight(_ rect: CGRect) {
        let local = rect.offsetBy(dx: -screen.minX, dy: -screen.minY)
        let full = CGRect(origin: .zero, size: screen.size)
        let r = local.intersection(full)
        shape.isHidden = r.isNull
        handles.isHidden = r.isNull
        badge.isHidden = r.isNull
        guard !r.isNull else {
            shades[0].frame = full
            for shade in shades.dropFirst() { shade.frame = .zero }
            return
        }
        shades[0].frame = CGRect(x: 0, y: 0, width: full.width, height: r.minY)
        shades[1].frame = CGRect(x: 0, y: r.maxY, width: full.width, height: full.height - r.maxY)
        shades[2].frame = CGRect(x: 0, y: r.minY, width: r.minX, height: r.height)
        shades[3].frame = CGRect(x: r.maxX, y: r.minY, width: full.width - r.maxX, height: r.height)
        shape.frame = local.insetBy(dx: -1.5, dy: -1.5)
    }

    func hover(_ rect: CGRect?) {
        highlight(rect ?? .null)
        handles.path = nil
        badge.isHidden = false
        badge.isWrapped = true
        badge.string = hint.text
        badge.frame = hint.frame
    }

    private lazy var hint: (text: NSAttributedString, frame: CGRect) = {
        let parts = [
            L("Drag to select"), L("Click a window"),
            L10n.leftToRight("⌘A") + " " + L("This display"), L10n.leftToRight("⇧⌘A") + " " + L("All displays"),
        ]
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let available = max(1, screen.width - 44)
        var rows = [String]()
        var line = ""
        for part in parts {
            let next = line.isEmpty ? part : line + "    " + part
            if !line.isEmpty && (next as NSString).size(withAttributes: [.font: font]).width > available {
                rows.append(line)
                line = part
            } else {
                line = next
            }
        }
        rows.append(line)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.baseWritingDirection = L10n.rtl ? .rightToLeft : .leftToRight
        let hint = NSAttributedString(
            string: rows.joined(separator: "\n"),
            attributes: [.font: font, .paragraphStyle: style, .foregroundColor: NSColor.white])
        let size = hint.boundingRect(with: NSSize(width: available, height: .greatestFiniteMagnitude),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading])
        let width = min(available, ceil(size.width) + 2)
        let height = ceil(size.height) + 6
        let frame = CGRect(x: round((screen.width - width) / 2) - 10, y: screen.height - height - 62,
                           width: width + 20, height: height)
        return (hint, frame)
    }()

    func select(_ rect: CGRect, scale: CGFloat, settled: Bool = false, toolbar: CGRect? = nil) {
        highlight(rect)
        guard !shape.isHidden else { return }
        if settled {
            let path = CGMutablePath()
            for (i, p) in shape.bounds.insetBy(dx: 1.5, dy: 1.5).handles.enumerated() where i != 4 {
                path.addRoundedRect(
                    in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8),
                    cornerWidth: 2, cornerHeight: 2)
            }
            handles.frame = shape.frame
            handles.path = path
        } else {
            handles.path = nil
        }
        let local = rect.offsetBy(dx: -screen.minX, dy: -screen.minY)
        badge.isWrapped = false
        badge.string = L10n.leftToRight("\(Int((rect.width * scale).rounded())) × \(Int((rect.height * scale).rounded()))")
        var frame = CGRect(
            x: min(screen.width - 128, max(10, local.minX)), y: max(10, local.minY - 30),
            width: 118, height: 21)
        if let toolbar, frame.intersects(toolbar.insetBy(dx: -6, dy: -6)) {
            frame.origin.y = toolbar.maxY + 22
        }
        badge.frame = frame
    }

    func stroke(_ mark: Mark, in session: Session) -> Bool {
        guard let art = session.art else { return false }
        let visible = art.rect.intersection(screen)
        shape.isHidden = visible.isNull
        guard !visible.isNull else { return false }
        shape.frame = visible.offsetBy(dx: -screen.minX, dy: -screen.minY)
        shape.masksToBounds = true
        var transform = CGAffineTransform(translationX: -visible.minX, y: -visible.minY)
        shape.path = mark.strokePath.cgPath.copy(using: &transform)
        shape.lineWidth = mark.width
        shape.strokeColor = mark.color.cgColor
        guard mark.tool == .arrow else { return false }
        let nearby = art.marks.compactMap { item -> UUID? in
            item.acceptsConnections && item.outerBounds.insetBy(dx: -16, dy: -16).contains(session.pointer)
                ? item.id : nil
        }
        guard nearby != ports || mark.end != endpoint else { return false }
        ports = nearby
        endpoint = mark.end
        return true
    }

    func remove() {
        for layer in shades + [shape, handles, badge] { layer.removeFromSuperlayer() }
    }
}
