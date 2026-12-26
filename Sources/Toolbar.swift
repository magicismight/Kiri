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

@MainActor final class Toolbar: NSView {
    private enum Action: Equatable {
        case tool(Tool)
        case color, width, size, border, labelBackground, style, format, undo, redo, clear, cancel, save, copy
    }
    private weak var session: Session?
    private var buttons: [(Action, NSButton)] = []
    private var offset: CGFloat = 6
    private let palette: [(String, NSColor)] = [
        ("Red", .systemRed), ("Orange", .systemOrange), ("Yellow", .systemYellow), ("Green", .systemGreen),
        ("Blue", .systemBlue), ("Purple", .systemPurple), ("White", .white), ("Black", .black),
    ]

    init(_ session: Session) {
        self.session = session
        super.init(frame: CGRect(x: 0, y: 0, width: 10, height: 44))
        wantsLayer = true
        layer?.cornerRadius = 22
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        buildControls()
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        // Keep the surface and symbols in the same appearance on light and dark captures.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(1).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
            update()
        }
    }

    private func buildControls() {
        for t in Tool.allCases { add(.tool(t), t.rawValue, t.hint) }
        divider()
        add(.color, "circle.fill", "Color")
        add(.format, "slider.horizontal.3", "Style")
        divider()
        add(.undo, "arrow.uturn.backward", "Undo · ⌘Z")
        add(.redo, "arrow.uturn.forward", "Redo · ⇧⌘Z")
        add(.clear, "eraser", "Clear Annotations · ⇧Delete")
        divider()
        add(.cancel, "xmark", "Cancel Capture")
        add(.save, "square.and.arrow.down", "Save PNG · ⌘S")
        add(.copy, "doc.on.doc.fill", "Copy · ⌘C or Return")
        frame.size.width = offset + 6
    }

    private func divider() {
        let line = NSBox(frame: CGRect(x: offset + 7, y: 12, width: 1, height: 20))
        line.boxType = .separator
        addSubview(line)
        offset += 15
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
        b.frame = CGRect(x: offset, y: 6, width: 32, height: 32)
        b.wantsLayer = true
        b.layer?.cornerRadius = 16
        b.toolTip = hint
        b.tag = buttons.count
        buttons.append((action, b))
        addSubview(b)
        offset += b.frame.width + 2
    }

    func update() {
        guard let s = session else { return }
        let mark = s.typing ?? s.art?.selected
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
            case .format:
                let tool = mark?.tool ?? s.tool
                b.toolTip =
                    tool == .text
                    ? "Style · Border and Text Size"
                    : tool == .arrow ? "Style · Line, Arrowhead and Label" : "Style"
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
        case .format: styleMenu()?.popUp(positioning: nil, at: .zero, in: button)
        default: menu(for: action, in: s).popUp(positioning: nil, at: .zero, in: button)
        }
    }

    @objc private func chose(_ item: NSMenuItem) {
        if let format = item.representedObject as? Format { session?.apply(format) }
    }

    func styleMenu() -> NSMenu? { session.map { menu(for: .format, in: $0) } }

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
        case .format:
            let tool = mark?.tool ?? s.tool
            func group(_ title: String, _ setting: Action) {
                let nested = self.menu(for: setting, in: s)
                let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                parent.submenu = nested
            }
            if tool == .text { group("Border", .border) } else { group("Line Width", .width) }
            if tool == .arrow {
                group("Line Style", .style)
                if mark?.text.isEmpty == false { group("Label Background", .labelBackground) }
            }
            if [.select, .arrow, .text].contains(tool) { group("Text Size", .size) }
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
