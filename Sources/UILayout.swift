import AppKit

@MainActor enum UILayout {
    static var direction: NSUserInterfaceLayoutDirection { L10n.rtl ? .rightToLeft : .leftToRight }

    static func frame(_ rect: NSRect, in width: CGFloat) -> NSRect {
        guard L10n.rtl else { return rect }
        return NSRect(x: width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    static func orient(_ view: NSView) {
        view.userInterfaceLayoutDirection = direction
        (view as? NSControl)?.cell?.userInterfaceLayoutDirection = direction
        if let label = view as? NSTextField {
            label.alignment = L10n.rtl ? .right : .left
            label.baseWritingDirection = L10n.rtl ? .rightToLeft : .leftToRight
        }
    }
}

extension NSTextField {
    func wrappedHeight(width: CGFloat) -> CGFloat {
        ceil(cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height)
    }
}
