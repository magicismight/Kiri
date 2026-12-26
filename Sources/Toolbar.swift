import AppKit

enum Format {
    case color(NSColor)
    case width(CGFloat)
    case fontSize(CGFloat)
    case border(NSColor?)
    case borderWidth(CGFloat)
    case arrow(ArrowStyle)
    case arrowheads(Arrowheads)
    case pattern(LinePattern)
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
            case .arrowheads(let ends): mark.arrowheads = ends
            case .pattern(let pattern): mark.pattern = pattern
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
            case .arrowheads(let ends): arrowheads = ends
            case .pattern(let value): pattern = value
            case .labelBackground: return
            }
            bar.update()
        }
    }

    func lineMenu(at point: CGPoint) -> NSMenu? {
        guard let line = art?.hit(point), line.tool == .arrow else { return nil }
        commitText()
        tool = .select
        art?.selection = line.id
        refresh()
        return bar.styleMenu()
    }
}

extension LinePattern {
    @MainActor var sample: NSImage {
        let image = NSImage(size: CGSize(width: 36, height: 16), flipped: false) { _ in
            let path = NSBezierPath()
            path.move(to: CGPoint(x: 1, y: 8))
            path.line(to: CGPoint(x: 35, y: 8))
            path.lineWidth = 2
            path.lineCapStyle = .round
            let dash = self.lengths(width: path.lineWidth)
            if !dash.isEmpty { path.setLineDash(dash, count: dash.count, phase: 0) }
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

// Drawing the highlight on the button keeps pointer feedback local to the palette.
@MainActor private final class PaletteButton: NSButton {
    private var hovering = false
    var isCurrent = false {
        didSet {
            guard oldValue != isCurrent else { return }
            setAccessibilitySelected(isCurrent)
            refreshHighlight()
        }
    }

    override var isEnabled: Bool {
        didSet { if oldValue != isEnabled { refreshHighlight() } }
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        refreshHighlight()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        refreshHighlight()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshHighlight()
    }

    private func refreshHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor.controlAccentColor
            let hover = NSColor.labelColor.withAlphaComponent(0.09)
            layer?.backgroundColor =
                (isCurrent ? accent : hovering && isEnabled ? hover : NSColor.clear).cgColor
            contentTintColor = isCurrent ? .alternateSelectedControlTextColor : .labelColor
        }
    }
}

@MainActor final class Toolbar: NSView {
    private enum Action: Equatable {
        case tool(Tool)
        case color, width, size, border, labelBackground, style, pattern, arrowheads, format
        case undo, redo, clear, cancel, save, copy
    }

    private enum Metrics {
        static let side: CGFloat = 32
        static let inset: CGFloat = 4
        static let height = side + 2 * inset
        static let step = side + 2
        static let sectionGap: CGFloat = 8
        static let formatGap: CGFloat = 10
    }

    private weak var session: Session?
    private var buttons: [(Action, PaletteButton)] = []
    private var backings: [CALayer] = []
    private var swatchColor: NSColor?
    private var showingLine = false
    private let palette: [(String, NSColor)] = [
        ("Red", .systemRed), ("Orange", .systemOrange), ("Yellow", .systemYellow), ("Green", .systemGreen),
        ("Blue", .systemBlue), ("Purple", .systemPurple), ("White", .white), ("Black", .black),
    ]

    init(_ session: Session, includesExport: Bool = true) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Annotations")
        buildControls(includesExport: includesExport)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    // A click in a gap between groups must never start a new capture on the canvas.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        // Stabilize the glass when moving between bright and dark regions of the same screenshot.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let solid = contrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            for backing in backings {
                backing.backgroundColor =
                    NSColor.windowBackgroundColor.withAlphaComponent(solid ? 1 : 0.86).cgColor
                backing.borderColor = NSColor.separatorColor.cgColor
                backing.borderWidth = contrast ? 1 : 0.5
            }
            swatchColor = nil
            update()
        }
    }

    private func buildControls(includesExport: Bool) {
        typealias Item = (Action, String, String)
        let tools: [Item] = Tool.allCases.map { (.tool($0), $0.rawValue, $0.hint) }
        var sections: [[Item]] = [
            tools + [(.color, "circle.fill", "Color"), (.format, "slider.horizontal.3", "Style")],
            [
                (.undo, "arrow.uturn.backward", "Undo · ⌘Z"), (.redo, "arrow.uturn.forward", "Redo · ⇧⌘Z"),
                (.clear, "eraser", "Clear All Annotations · ⇧Delete"),
            ],
        ]
        if includesExport {
            sections.append([
                (.cancel, "xmark", "Cancel Capture · ⌘W"), (.save, "square.and.arrow.down", "Save PNG · ⌘S"),
                (.copy, "doc.on.doc", "Copy · ⌘C or Return"),
            ])
        }
        let strip = NSView()
        var x: CGFloat = 0
        for section in sections {
            let row = NSView()
            var offset = Metrics.inset
            for (action, name, hint) in section {
                if action == .color {
                    let line = NSBox(
                        frame: CGRect(x: offset + Metrics.formatGap / 2, y: 12, width: 1, height: 16))
                    line.boxType = .separator
                    row.addSubview(line)
                    offset += Metrics.formatGap
                }
                let button = makeButton(action, name, hint)
                button.setFrameOrigin(CGPoint(x: offset + 1, y: Metrics.inset))
                row.addSubview(button)
                offset += Metrics.step
            }
            let frame = CGRect(x: x, y: 0, width: offset + Metrics.inset, height: Metrics.height)
            let backing = CALayer()
            backing.frame = frame
            backing.cornerRadius = frame.height / 2
            backing.shadowColor = NSColor.black.cgColor
            backing.shadowOpacity = 0.20
            backing.shadowRadius = 5
            backing.shadowOffset = CGSize(width: 0, height: -2)
            backing.shadowPath = CGPath(
                roundedRect: backing.bounds, cornerWidth: backing.cornerRadius,
                cornerHeight: backing.cornerRadius, transform: nil)
            layer?.addSublayer(backing)
            backings.append(backing)
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = backing.cornerRadius
            row.frame = glass.bounds
            glass.contentView = row
            strip.addSubview(glass)
            x = frame.maxX + Metrics.sectionGap
        }
        setFrameSize(NSSize(width: x - Metrics.sectionGap, height: Metrics.height))
        strip.frame = bounds
        let container = NSGlassEffectContainerView(frame: bounds)
        container.contentView = strip
        addSubview(container)
    }

    private func makeButton(_ action: Action, _ name: String, _ hint: String) -> PaletteButton {
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: hint)!
        let b = PaletteButton(image: symbol, target: self, action: #selector(pressed))
        b.imagePosition = .imageOnly
        b.bezelStyle = .toolbar
        b.isBordered = false
        b.contentTintColor = .labelColor
        b.setAccessibilityLabel(hint)
        if case .tool(let tool) = action {
            b.setAccessibilityIdentifier("kiri.tool.\(tool)")
        } else {
            b.setAccessibilityIdentifier("kiri.action.\(action)")
        }
        b.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        b.setFrameSize(NSSize(width: Metrics.side, height: Metrics.side))
        b.wantsLayer = true
        b.layer?.cornerRadius = Metrics.side / 2
        b.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: b, userInfo: nil))
        b.toolTip = hint
        b.tag = buttons.count
        buttons.append((action, b))
        return b
    }

    private func swatch(for color: NSColor) -> NSImage {
        NSImage(size: CGSize(width: 20, height: 20), flipped: false) { rect in
            let chip = NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
            color.setFill()
            chip.fill()
            NSColor.labelColor.withAlphaComponent(0.20).setStroke()
            chip.lineWidth = 0.5
            chip.stroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            NSColor.labelColor.withAlphaComponent(0.35).setStroke()
            ring.lineWidth = 1
            ring.stroke()
            return true
        }
    }

    func update() {
        guard let s = session else { return }
        let mark = s.typing ?? s.art?.selected
        for (action, b) in buttons {
            b.isCurrent = action == .tool(s.tool)
            switch action {
            case .tool(.arrow):
                let line = s.arrowheads == .none
                if line != showingLine {
                    showingLine = line
                    b.image = NSImage(
                        systemSymbolName: line ? "line.diagonal" : Tool.arrow.rawValue,
                        accessibilityDescription: Tool.arrow.hint)
                }
            case .color:
                let color = mark?.color ?? s.color
                if color != swatchColor {
                    swatchColor = color
                    b.image = swatch(for: color)
                    let name = palette.first { $0.1 == color }?.0 ?? "Custom"
                    b.setAccessibilityValue(name)
                    b.toolTip = "Color · \(name)"
                }
            case .format:
                let tool = mark?.tool ?? s.tool
                let hint =
                    tool == .text
                    ? "Style · Border and Text Size"
                    : tool == .arrow ? "Style · Line, Path and Arrowheads" : "Style"
                b.toolTip = hint
                b.setAccessibilityLabel(hint)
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
        func item(_ title: String, _ value: Format, _ selected: Bool, image: NSImage? = nil, in list: NSMenu)
        {
            let row = list.addItem(withTitle: title, action: #selector(chose), keyEquivalent: "")
            row.target = self
            row.representedObject = value
            row.image = image
            row.state = selected ? .on : .off
        }
        switch action {
        case .format:
            let tool = mark?.tool ?? s.tool
            func group(_ title: String, _ setting: Action, _ symbol: String) {
                let nested = self.menu(for: setting, in: s)
                let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                parent.image = setting == .pattern
                    ? (mark?.pattern ?? s.pattern).sample
                    : NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                parent.submenu = nested
            }
            if tool == .arrow {
                group("Line Style", .pattern, "line.diagonal")
            }
            if tool == .text {
                group("Border", .border, "rectangle")
            } else {
                group("Line Width", .width, "lineweight")
            }
            if tool == .arrow {
                group("Path", .style, (mark?.arrowStyle ?? s.arrowStyle).symbol)
                group("Arrowheads", .arrowheads, (mark?.arrowheads ?? s.arrowheads).symbol)
                if mark?.text.isEmpty == false {
                    group("Label Background", .labelBackground, "character.textbox")
                }
            }
            if [.select, .arrow, .text].contains(tool) {
                group("Text Size", .size, "textformat.size")
            }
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
                    item(
                        name, .labelBackground(color), mark?.labelBackground == color, image: image, in: menu)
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
        case .pattern:
            for pattern in LinePattern.allCases {
                item(pattern.rawValue.capitalized, .pattern(pattern), pattern == (mark?.pattern ?? s.pattern),
                     image: pattern.sample, in: menu)
            }
        case .arrowheads:
            for ends in Arrowheads.allCases {
                item(ends.rawValue.capitalized, .arrowheads(ends), ends == (mark?.arrowheads ?? s.arrowheads),
                     image: NSImage(systemSymbolName: ends.symbol, accessibilityDescription: nil), in: menu)
            }
        case .style:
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
