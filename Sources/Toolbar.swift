import AppKit

@MainActor final class Toolbar: NSGlassEffectView {
    private let strip = NSView()
    weak var session: Session?
    private var buttons: [NSButton] = []
    private var offset: CGFloat = 6
    private let palette: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .white, .black,
    ]

    init(_ session: Session) {
        self.session = session
        super.init(frame: CGRect(x: 0, y: 0, width: 10, height: 44))
        cornerRadius = 22
        contentView = strip
        for tool in Tool.allCases { add(tool.rawValue, tool.hint) }
        divider()
        add("circle.fill", "颜色")
        add("lineweight", "线条粗细")
        add("textformat.size", "字号")
        divider()
        add("arrow.uturn.backward", "撤销 · ⌘Z")
        add("arrow.uturn.forward", "重做 · ⇧⌘Z")
        add("eraser", "清空标注 · Delete")
        divider()
        add("xmark", "取消 · Esc")
        add("square.and.arrow.down", "存储 PNG · ⌘S")
        add("doc.on.doc.fill", "复制 · ⌘C 或回车")
        frame.size.width = offset + 6
        strip.frame = bounds
    }

    required init?(coder: NSCoder) { fatalError() }

    private func divider() {
        let line = NSBox(frame: CGRect(x: offset + 4, y: 12, width: 1, height: 20))
        line.boxType = .separator
        strip.addSubview(line)
        offset += 9
    }

    private func add(_ name: String, _ hint: String) {
        let symbol =
            NSImage(systemSymbolName: name, accessibilityDescription: hint) ?? NSImage(
                named: NSImage.actionTemplateName)!
        let b = NSButton(image: symbol, target: self, action: #selector(pressed))
        b.imagePosition = .imageOnly
        b.bezelStyle = .regularSquare
        b.isBordered = false
        b.setAccessibilityLabel(hint)
        b.focusRingType = .none
        b.symbolConfiguration = .init(pointSize: 16, weight: .medium)
        b.frame = CGRect(x: offset, y: 6, width: 32, height: 32)
        b.wantsLayer = true
        b.layer?.cornerRadius = 16
        b.toolTip = hint
        b.tag = buttons.count
        buttons.append(b)
        strip.addSubview(b)
        offset += 34
    }

    func update() {
        guard let s = session else { return }
        for b in buttons {
            let i = b.tag
            let selected = i < Tool.allCases.count && Tool.allCases[i] == s.tool
            b.layer?.backgroundColor =
                (selected
                ? NSColor.controlAccentColor.withAlphaComponent(0.20)
                : i == 13 ? NSColor.controlAccentColor : NSColor.clear)
                .cgColor
            switch i {
            case 8: b.isEnabled = !s.past.isEmpty
            case 9: b.isEnabled = !s.future.isEmpty
            case 10: b.isEnabled = !(s.art?.marks.isEmpty ?? true)
            default: break
            }
            b.contentTintColor = i == 5 ? s.color : i == 13 ? .white : selected ? .controlAccentColor : .labelColor
        }
    }

    @objc func pressed(_ button: NSButton) {
        guard let s = session else { return }
        s.commitText()
        switch button.tag {
        case 0..<5: s.pick(Tool.allCases[button.tag])
        case 5...7: menu(button)
        case 8: s.undo()
        case 9: s.redo()
        case 10: s.clear()
        case 11: s.finish()
        case 12: s.output(save: true)
        case 13: s.output(save: false)
        default: break
        }
    }

    @objc func chose(_ item: NSMenuItem) {
        guard let s = session else { return }
        if let c = item.representedObject as? NSColor {
            s.color = c
        } else if item.tag == 6 {
            s.width = CGFloat(Int(item.title) ?? 3)
        } else {
            s.fontSize = CGFloat(Int(item.title) ?? 24)
        }
        update()
    }

    private func menu(_ b: NSButton) {
        guard let s = session else { return }
        let menu = NSMenu()
        let color = b.tag == 5
        let values =
            color
            ? ["红", "橙", "黄", "绿", "蓝", "紫", "白", "黑"]
            : (b.tag == 6 ? [1, 2, 3, 4, 6, 8, 12, 16] : [12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 80, 96]).map(
                String.init)
        for (i, title) in values.enumerated() {
            let item = menu.addItem(withTitle: title, action: #selector(chose), keyEquivalent: "")
            item.target = self
            item.tag = b.tag
            if color {
                let c = palette[i]
                item.representedObject = c
                let image = NSImage(size: CGSize(width: 18, height: 18))
                image.lockFocus()
                c.setFill()
                NSBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 16, height: 16)).fill()
                image.unlockFocus()
                item.image = image
                if s.color == c { item.state = .on }
            } else if Int(title) == Int(b.tag == 6 ? s.width : s.fontSize) {
                item.state = .on
            }
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: 0), in: b)
    }
}
