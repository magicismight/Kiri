import AppKit

private extension Tool {
    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .box: "rectangle"
        case .arrow: "arrow.up.right"
        case .pen: "scribble"
        case .text: "textformat"
        case .redact: "rectangle.fill"
        case .mosaic: "checkerboard.rectangle"
        }
    }

    @MainActor var hint: String {
        switch self {
        case .select: L("Select or move") + " · " + L10n.leftToRight("V")
        case .box: L("Rectangle") + " · " + L10n.leftToRight("R")
        case .arrow: L("Arrow") + " · " + L10n.leftToRight("A") + "    " + L("Line") + " · " + L10n.leftToRight("L")
        case .pen: L("Pen") + " · " + L10n.leftToRight("P")
        case .text: L("Text") + " · " + L10n.leftToRight("T")
        case .redact: L("Black out") + " · " + L10n.leftToRight("B")
        case .mosaic: L("Pixelate") + " · " + L10n.leftToRight("M")
        }
    }
}

extension Session {
    func lineMenu(at point: CGPoint) -> NSMenu? {
        guard let line = art?.hit(point), line.tool == .arrow else { return nil }
        commitText()
        tool = .select
        art?.selection = .mark(line.id)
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

@MainActor private final class PaletteButton: NSButton {
    private var hovering = false
    var inPreview = false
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
            if inPreview && isCurrent {
                layer?.backgroundColor = accent.withAlphaComponent(0.14).cgColor
                contentTintColor = accent
            } else {
                layer?.backgroundColor =
                    (isCurrent ? accent : hovering && isEnabled ? hover : NSColor.clear).cgColor
                contentTintColor = isCurrent ? .alternateSelectedControlTextColor : .labelColor
            }
        }
    }
}

@MainActor final class Toolbar: NSView {
    private enum Action: Equatable {
        case tool(Tool)
        case color, width, size, blockSize, brushSize, border, labelBackground, style, pattern, arrowheads, format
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
        (L("Red"), .systemRed), (L("Orange"), .systemOrange), (L("Yellow"), .systemYellow), (L("Green"), .systemGreen),
        (L("Blue"), .systemBlue), (L("Purple"), .systemPurple), (L("White"), .white), (L("Black"), .black),
    ]

    init(_ session: Session? = nil, inPreview: Bool = false) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(L("Annotations"))
        buildControls(inPreview: inPreview)
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    func attach(to session: Session) {
        self.session = session
        session.bar = self
    }

    // A click in a gap between groups must never start a new capture on the canvas.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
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

    private func buildControls(inPreview: Bool) {
        typealias Item = (Action, String, String)
        let tools: [Item] = Tool.allCases.map { (.tool($0), $0.symbol, $0.hint) }
        var sections: [[Item]] = [
            tools + [(.color, "circle.fill", L("Color")), (.format, "slider.horizontal.3", L("Style"))],
            [
                (.undo, "arrow.uturn.backward", L("Undo") + " · " + L10n.leftToRight("⌘Z")), (.redo, "arrow.uturn.forward", L("Redo") + " · " + L10n.leftToRight("⇧⌘Z")),
                (.clear, "eraser", L("Clear all annotations") + " · " + L10n.leftToRight("⇧⌫")),
            ],
        ]
        if !inPreview {
            sections.append([
                (.cancel, "xmark", L("Cancel capture") + " · " + L10n.leftToRight("⌘W")), (.save, "square.and.arrow.down", L("Save PNG") + " · " + L10n.leftToRight("⌘S")),
                (.copy, "doc.on.doc", L("Copy") + " · " + L10n.leftToRight("⌘C / ↩")),
            ])
        }
        let strip = NSView()
        userInterfaceLayoutDirection = UILayout.direction
        let totalWidth = sections.reduce(CGFloat(0)) { $0 + CGFloat($1.count) * Metrics.step + 2 * Metrics.inset }
            + Metrics.formatGap + CGFloat(sections.count - 1) * Metrics.sectionGap
        func separate(at x: CGFloat, in view: NSView) {
            let line = NSBox(frame: CGRect(x: x, y: 12, width: 1, height: 16))
            line.boxType = .separator
            view.addSubview(line)
        }
        var x: CGFloat = 0
        for section in sections {
            let row = NSView()
            var offset = Metrics.inset
            for (action, name, hint) in section {
                if action == .color {
                    separate(at: offset + Metrics.formatGap / 2, in: row)
                    offset += Metrics.formatGap
                }
                let button = makeButton(action, name, hint)
                if inPreview {
                    button.inPreview = true
                    button.layer?.cornerRadius = 8
                }
                button.setFrameOrigin(CGPoint(x: offset + 1, y: Metrics.inset))
                row.addSubview(button)
                offset += Metrics.step
            }
            let width = offset + Metrics.inset
            let frame = UILayout.frame(CGRect(x: x, y: 0, width: width, height: Metrics.height), in: totalWidth)
            for view in row.subviews { view.frame = UILayout.frame(view.frame, in: width) }
            x += width + Metrics.sectionGap
            if inPreview {
                if frame.minX > 0 { separate(at: frame.minX - Metrics.sectionGap / 2, in: strip) }
                row.frame = frame
                strip.addSubview(row)
                continue
            }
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
        }
        setFrameSize(NSSize(width: totalWidth, height: Metrics.height))
        strip.frame = bounds
        if inPreview {
            addSubview(strip)
            return
        }
        let container = NSGlassEffectContainerView(frame: bounds)
        container.contentView = strip
        addSubview(container)
    }

    private func makeButton(_ action: Action, _ name: String, _ hint: String) -> PaletteButton {
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: hint)!
        let b = PaletteButton(frame: CGRect(x: 0, y: 0, width: Metrics.side, height: Metrics.side))
        b.image = symbol
        b.target = self
        b.action = #selector(pressed)
        UILayout.orient(b)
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
        let tool = mark?.tool ?? s.tool
        let group = s.art?.selection == .all ? s.art?.marks : nil
        for (action, b) in buttons {
            b.isCurrent = action == .tool(s.tool)
            switch action {
            case .tool(.arrow):
                let line = s.arrowheads == .none
                if line != showingLine {
                    showingLine = line
                    b.image = NSImage(
                        systemSymbolName: line ? "line.diagonal" : Tool.arrow.symbol,
                        accessibilityDescription: Tool.arrow.hint)
                }
            case .color:
                let colored = group?.filter { !$0.tool.isMask }
                b.isEnabled = colored.map { !$0.isEmpty } ?? !tool.isMask
                let color = colored?.first?.color ?? mark?.color ?? s.color
                if !b.isEnabled || colored?.contains(where: { $0.color != color }) == true {
                    swatchColor = nil
                    b.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: L("Color"))
                    b.setAccessibilityValue(nil)
                    b.toolTip = L("Color")
                    continue
                }
                if color != swatchColor {
                    swatchColor = color
                    b.image = swatch(for: color)
                    let name = palette.first { $0.1 == color }?.0 ?? L("Custom")
                    b.setAccessibilityValue(name)
                    b.toolTip = L("Color") + " · " + name
                }
            case .format:
                b.isEnabled = group?.contains { $0.tool != .redact } ?? (tool != .redact)
                let hint =
                    tool == .text
                    ? L("Border and text size")
                    : tool == .arrow ? L("Line style, path and arrowheads")
                    : L("Style")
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
        if let mode = item.representedObject as? Mosaic.Mode { session?.pick(.mosaic, mosaicMode: mode) }
    }

    func styleMenu() -> NSMenu? { session.map { menu(for: .format, in: $0) } }

    private func menu(for action: Action, in s: Session) -> NSMenu {
        let menu = NSMenu()
        menu.userInterfaceLayoutDirection = UILayout.direction
        func points(_ number: CGFloat) -> String {
            L("%@ pt", Int(number).formatted(.number.locale(Locale(identifier: L10n.code))))
        }
        let mark = s.art?.selected
        let groupMarks = s.art?.selection == .all ? s.art?.marks : nil
        let border = mark == nil ? s.border : mark?.border
        func item(_ title: String, _ value: Format, _ selected: Bool, image: NSImage? = nil, in list: NSMenu)
        {
            let row = list.addItem(withTitle: title, action: #selector(chose), keyEquivalent: "")
            row.target = self
            row.representedObject = value
            row.image = image
            row.state = selected ? .on : .off
            if let groupMarks {
                func check(_ marks: [Mark], _ matches: (Mark) -> Bool) -> NSControl.StateValue {
                    guard marks.contains(where: matches) else { return .off }
                    return marks.allSatisfy(matches) ? .on : .mixed
                }
                switch value {
                case .color(let color): row.state = check(groupMarks.filter { !$0.tool.isMask }) { $0.color == color }
                case .width(let width):
                    row.state = check(groupMarks.filter { $0.tool.hasStroke }) { $0.width == width }
                case .blockSize(let size):
                    row.state = check(groupMarks.filter { $0.tool == .mosaic }) { $0.blockSize == size }
                case .brushSize(let size):
                    row.state = check(groupMarks.filter { $0.isMosaicBrush }) { $0.width == size }
                case .fontSize(let size):
                    row.state = check(groupMarks.filter { $0.tool == .text || $0.tool == .arrow }) { $0.fontSize == size }
                default: break
                }
            }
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
            if s.tool == .mosaic && mark == nil && groupMarks == nil {
                for (mode, title, symbol) in [
                    (Mosaic.Mode.brush, L("Brush"), "paintbrush"),
                    (.rectangle, L("Rectangle"), Tool.box.symbol),
                ] {
                    let row = menu.addItem(withTitle: title, action: #selector(chose), keyEquivalent: "")
                    row.target = self
                    row.representedObject = mode
                    row.state = mode == s.mosaicMode ? .on : .off
                    row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                }
                menu.addItem(.separator())
            }
            if s.isPaintingMosaic || mark?.isMosaicBrush == true || groupMarks?.contains(where: { $0.isMosaicBrush }) == true {
                group(L("Brush size"), .brushSize, "paintbrush")
            }
            if tool == .mosaic || groupMarks?.contains(where: { $0.tool == .mosaic }) == true {
                group(L("Block size"), .blockSize, Tool.mosaic.symbol)
            }
            if let groupMarks {
                if groupMarks.contains(where: { $0.tool.hasStroke }) {
                    group(L("Line width"), .width, "lineweight")
                }
                if groupMarks.contains(where: { $0.tool == .text || $0.tool == .arrow }) {
                    group(L("Text size"), .size, "textformat.size")
                }
                break
            }
            if tool.isMask { break }
            if tool == .arrow {
                group(L("Line style"), .pattern, "line.diagonal")
            }
            if tool == .text {
                group(L("Border"), .border, "rectangle")
            } else {
                group(L("Line width"), .width, "lineweight")
            }
            if tool == .arrow {
                group(L("Path"), .style, (mark?.arrowStyle ?? s.arrowStyle).symbol)
                group(L("Arrowheads"), .arrowheads, (mark?.arrowheads ?? s.arrowheads).symbol)
                if mark?.text.isEmpty == false {
                    group(L("Label background"), .labelBackground, "character.textbox")
                }
            }
            if [.select, .arrow, .text].contains(tool) {
                group(L("Text size"), .size, "textformat.size")
            }
        case .border, .color, .labelBackground:
            if action == .labelBackground {
                item(L("No background"), .labelBackground(nil), mark?.labelBackground == nil, in: menu)
                menu.addItem(.separator())
            } else if action == .border {
                if border == nil {
                    item(L("Add border"), .border(mark?.color ?? s.color), false, in: menu)
                } else {
                    item(L("Remove border"), .border(nil), false, in: menu)
                }
                let widths = NSMenu()
                widths.userInterfaceLayoutDirection = UILayout.direction
                for w: CGFloat in [1, 2, 3, 4, 6, 8] {
                    item(points(w), .borderWidth(w), w == (mark?.width ?? s.borderWidth), in: widths)
                }
                menu.addItem(withTitle: L("Border width"), action: nil, keyEquivalent: "").submenu = widths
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
                item(points(w), .width(w), w == (mark?.width ?? s.width), in: menu)
            }
        case .blockSize:
            for size in Mosaic.sizes {
                item(points(CGFloat(size)), .blockSize(size), size == (mark?.blockSize ?? s.blockSize), in: menu)
            }
        case .brushSize:
            for size in Mosaic.brushSizes {
                item(points(size), .brushSize(size), size == (mark?.width ?? s.brushSize), in: menu)
            }
        case .size:
            for size: CGFloat in [12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 80, 96] {
                item(points(size), .fontSize(size), size == (mark?.fontSize ?? s.fontSize), in: menu)
            }
        case .pattern:
            for pattern in LinePattern.allCases {
                let label = L(pattern == .dashDot ? "Dash-dot" : pattern.rawValue.capitalized)
                item(label, .pattern(pattern), pattern == (mark?.pattern ?? s.pattern), image: pattern.sample, in: menu)
            }
        case .arrowheads:
            for ends in Arrowheads.allCases {
                item(L(ends.rawValue.capitalized), .arrowheads(ends), ends == (mark?.arrowheads ?? s.arrowheads),
                     image: NSImage(systemSymbolName: ends.symbol, accessibilityDescription: nil), in: menu)
            }
        case .style:
            for style in ArrowStyle.allCases {
                item(
                    L(style.rawValue), .arrow(style), style == (mark?.arrowStyle ?? s.arrowStyle),
                    image: NSImage(systemSymbolName: style.symbol, accessibilityDescription: L(style.rawValue)),
                    in: menu)
            }
        default: break
        }
        return menu
    }
}
