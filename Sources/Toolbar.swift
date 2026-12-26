import AppKit

enum Format {
    case color(NSColor)
    case width(CGFloat)
    case fontSize(CGFloat)
    case border(NSColor?)
    case borderWidth(CGFloat)
    case arrow(ArrowStyle)
    case tip(Bool)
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
            case .tip(let enabled): mark.showsTip = enabled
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
            case .tip(let enabled): showsTip = enabled
            case .labelBackground: return
            }
            bar.update()
        }
    }
}

@MainActor final class Toolbar: NSGlassEffectView {
    private enum Action: Equatable {
        case tool(Tool)
        case color, width, size, border, labelBackground, style, undo, redo, clear, cancel, save, copy
    }
    private let strip = NSView()
    private weak var session: Session?
    private var buttons: [(Action, NSButton)] = []
    private var offset: CGFloat = 6
    private var layoutTool: Tool?
    private var layoutHasLabel = false
    private let palette: [(String, NSColor)] = [
        ("Red", .systemRed), ("Orange", .systemOrange), ("Yellow", .systemYellow), ("Green", .systemGreen),
        ("Blue", .systemBlue), ("Purple", .systemPurple), ("White", .white), ("Black", .black),
    ]

    init(_ session: Session) {
        self.session = session
        super.init(frame: CGRect(x: 0, y: 0, width: 10, height: 44))
        cornerRadius = 22
        contentView = strip
        update()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func layout(for tool: Tool, hasLabel: Bool) {
        layoutTool = tool
        layoutHasLabel = hasLabel
        offset = 6
        strip.subviews.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for t in Tool.allCases { add(.tool(t), t.rawValue, t.hint) }
        divider()
        add(.color, "circle.fill", tool == .text ? "Text Color" : "Color")
        if tool == .text {
            add(.border, "chevron.down", "Text Border")
            add(.size, "textformat.size", "Font Size")
        } else {
            add(.width, "lineweight", "Line Width")
            if tool == .arrow {
                add(.style, "arrow.right", "Line Style and Arrowhead")
                add(.size, "textformat.size", "Label Size")
                if hasLabel { add(.labelBackground, "chevron.down", "Label Background") }
            }
            if tool == .select { add(.size, "textformat.size", "Font Size") }
        }
        divider()
        add(.undo, "arrow.uturn.backward", "Undo · ⌘Z")
        add(.redo, "arrow.uturn.forward", "Redo · ⇧⌘Z")
        add(.clear, "eraser", "Clear Annotations · ⇧Delete")
        divider()
        add(.cancel, "xmark", "Cancel Capture")
        add(.save, "square.and.arrow.down", "Save PNG · ⌘S")
        add(.copy, "doc.on.doc.fill", "Copy · ⌘C or Return")
        frame.size.width = offset + 6
        strip.frame = bounds
    }

    private func divider() {
        let line = NSBox(frame: CGRect(x: offset + 4, y: 12, width: 1, height: 20))
        line.boxType = .separator
        strip.addSubview(line)
        offset += 9
    }

    private func add(_ action: Action, _ name: String, _ hint: String) {
        let symbol =
            NSImage(systemSymbolName: name, accessibilityDescription: hint) ?? NSImage(
                named: NSImage.actionTemplateName)!
        let b = NSButton(image: symbol, target: self, action: #selector(pressed))
        b.imagePosition = .imageOnly
        b.bezelStyle = .regularSquare
        b.isBordered = false
        b.setAccessibilityLabel(hint)
        if case .tool(let tool) = action {
            b.setAccessibilityIdentifier("kiri.tool.\(tool)")
        } else {
            b.setAccessibilityIdentifier("kiri.action.\(action)")
        }
        b.focusRingType = .none
        b.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        let titled = action == .border || action == .labelBackground
        if titled {
            b.title = action == .border ? "Border" : "Background"
            b.font = .systemFont(ofSize: 13, weight: .medium)
            b.imagePosition = .imageTrailing
            b.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        }
        b.frame = CGRect(x: offset, y: 6, width: titled ? ceil(b.fittingSize.width) + 14 : 32, height: 32)
        b.wantsLayer = true
        b.layer?.cornerRadius = 16
        b.toolTip = hint
        b.tag = buttons.count
        buttons.append((action, b))
        strip.addSubview(b)
        offset += b.frame.width + 2
    }

    func update() {
        guard let s = session else { return }
        let mark = s.typing ?? s.art?.selected
        let tool = mark?.tool ?? s.tool
        let hasLabel = tool == .arrow && (s.typing != nil || mark?.text.isEmpty == false)
        if layoutTool != tool || layoutHasLabel != hasLabel { layout(for: tool, hasLabel: hasLabel) }
        for (action, b) in buttons {
            let selected = action == .tool(s.tool)
            b.layer?.backgroundColor =
                (selected
                ? NSColor.controlAccentColor.withAlphaComponent(0.20)
                : action == .copy ? NSColor.controlAccentColor : NSColor.clear).cgColor
            b.contentTintColor = action == .copy ? .white : selected ? .controlAccentColor : .labelColor
            switch action {
            case .tool(.arrow):
                let symbol = s.tool == .arrow && !s.showsTip ? "line.diagonal" : Tool.arrow.rawValue
                b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: Tool.arrow.hint)
            case .color: b.contentTintColor = mark?.color ?? s.color
            case .labelBackground:
                b.layer?.backgroundColor = mark?.labelBackground?.withAlphaComponent(0.2).cgColor
            case .border:
                if let c = mark == nil ? s.border : mark?.border {
                    b.layer?.backgroundColor = c.withAlphaComponent(0.2).cgColor
                }
            case .style:
                let style = mark?.arrowStyle ?? s.arrowStyle
                let symbol = (mark?.showsTip ?? s.showsTip) ? style.symbol : "line.diagonal"
                b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: style.rawValue)
            case .undo: b.isEnabled = !s.past.isEmpty || s.typing != nil
            case .redo: b.isEnabled = !s.future.isEmpty
            case .clear: b.isEnabled = !(s.art?.marks.isEmpty ?? true) || s.typing != nil
            default: break
            }
        }
    }

    @objc private func pressed(_ button: NSButton) {
        guard let s = session else { return }
        let action = buttons[button.tag].0
        s.commitText()
        switch action {
        case .tool(let tool): s.pick(tool)
        case .undo: s.undo()
        case .redo: s.redo()
        case .clear: s.clear()
        case .cancel: s.finish()
        case .save: s.output(save: true)
        case .copy: s.output(save: false)
        default:
            guard let b = buttons.first(where: { $0.0 == action })?.1 else { return }
            menu(for: action, in: s).popUp(positioning: nil, at: CGPoint(x: 0, y: 0), in: b)
        }
    }

    @objc private func chose(_ item: NSMenuItem) {
        if let format = item.representedObject as? Format { session?.apply(format) }
    }

    private func menu(for action: Action, in s: Session) -> NSMenu {
        let menu = NSMenu()
        let mark = s.art?.selected
        let border = mark == nil ? s.border : mark?.border
        func item(_ title: String, _ value: Format, _ selected: Bool, image: NSImage? = nil, in list: NSMenu) {
            let row = list.addItem(withTitle: title, action: #selector(chose), keyEquivalent: "")
            row.target = self
            row.representedObject = value
            row.image = image
            row.state = selected ? .on : .off
        }
        switch action {
        case .border, .color, .labelBackground:
            if action == .labelBackground {
                item("No Background", .labelBackground(nil), mark?.labelBackground == nil, in: menu)
                menu.addItem(.separator())
            } else if action == .border {
                if border == nil {
                    item("Add Border", .border(mark?.color ?? s.color), false, in: menu)
                } else {
                    item("Remove Border", .border(nil), false, in: menu)
                }
                let widths = NSMenu()
                for w: CGFloat in [1, 2, 3, 4, 6, 8] {
                    item("\(Int(w)) pt", .borderWidth(w), w == (mark?.width ?? s.borderWidth), in: widths)
                }
                menu.addItem(withTitle: "Border Width", action: nil, keyEquivalent: "").submenu = widths
                menu.addItem(.separator())
            }
            for (name, color) in palette {
                let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { _ in
                    let path = NSBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 16, height: 16))
                    color.setFill()
                    path.fill()
                    NSColor.separatorColor.setStroke()
                    path.stroke()
                    return true
                }
                if action == .labelBackground {
                    item(name, .labelBackground(color), mark?.labelBackground == color, image: image, in: menu)
                } else if action == .border {
                    item(name, .border(color), border == color, image: image, in: menu)
                } else {
                    item(name, .color(color), color == (mark?.color ?? s.color), image: image, in: menu)
                }
            }
        case .width:
            for w: CGFloat in [1, 2, 3, 4, 6, 8, 12, 16] {
                item("\(Int(w)) pt", .width(w), w == (mark?.width ?? s.width), in: menu)
            }
        case .size:
            for size: CGFloat in [12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 80, 96] {
                item("\(Int(size)) pt", .fontSize(size), size == (mark?.fontSize ?? s.fontSize), in: menu)
            }
        case .style:
            let tip = mark?.showsTip ?? s.showsTip
            item(tip ? "Remove Arrowhead" : "Add Arrowhead", .tip(!tip), false, in: menu)
            menu.addItem(.separator())
            for style in ArrowStyle.allCases {
                item(
                    style.rawValue, .arrow(style), style == (mark?.arrowStyle ?? s.arrowStyle),
                    image: NSImage(systemSymbolName: style.symbol, accessibilityDescription: style.rawValue),
                    in: menu)
            }
        default: break
        }
        return menu
    }
}
