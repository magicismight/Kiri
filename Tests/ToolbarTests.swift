import AppKit

extension Smoke {
    @MainActor static func exerciseToolbar(_ screen: Display) {
        let bar = Toolbar()
        let editor = Session([screen])
        bar.attach(to: editor)
        let panel = Overlay(display: screen, session: editor)
        editor.panels = [panel]
        defer { editor.finish() }
        let canvas = panel.canvas
        precondition(canvas.wantsUpdateLayer && !canvas.isOpaque)
        let background = panel.contentView?.layer?.sublayers?.first?.contents as AnyObject?
        precondition(background === screen.image)
        let r = screen.rect
        let selection = CGRect(x: r.minX, y: r.minY + 30, width: 210, height: 130)
        editor.hover = selection
        canvas.updateLayer()
        editor.down(at: selection.origin)
        let corner = CGPoint(x: selection.maxX, y: selection.maxY)
        editor.drag(to: corner)
        editor.up(at: corner)
        canvas.updateLayer()
        precondition(canvas.wantsUpdateLayer && editor.bar === bar && editor.art?.rect == selection)
        panel.contentView?.layoutSubtreeIfNeeded()
        let initial = bar.frame
        precondition(initial.minY > selection.maxY - r.minY && initial.minX > 0)

        func buttons(in view: NSView) -> [NSButton] {
            if let button = view as? NSButton, button.accessibilityIdentifier().hasPrefix("kiri.") {
                return [button]
            }
            return view.subviews.flatMap { buttons(in: $0) }
        }
        let controls = buttons(in: bar)
        precondition(controls.count == Tool.allCases.count + 8)
        let names = Dictionary(uniqueKeysWithValues: controls.map { ($0.accessibilityIdentifier(), $0) })
        var targets: [CGRect] = []
        for button in controls {
            let target = bar.convert(button.bounds, from: button)
            precondition(target.width >= 32 && target.height >= 32 && bar.bounds.contains(target))
            precondition(!targets.contains { $0.intersects(target) })
            precondition(button.image != nil && button.toolTip != nil)
            let center = CGPoint(x: target.midX + bar.frame.minX, y: target.midY + bar.frame.minY)
            precondition(!button.isEnabled || bar.hitTest(center) === button)
            targets.append(target)
        }
        let undo = names["kiri.action.undo"]!
        let redo = names["kiri.action.redo"]!
        let clear = names["kiri.action.clear"]!
        precondition(!undo.isEnabled && !redo.isEnabled && !clear.isEnabled)
        let style = names["kiri.action.format"]!
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        style.mouseEntered(with: event)
        precondition((style.layer?.backgroundColor?.alpha ?? 0) > 0)
        style.mouseExited(with: event)
        precondition(style.layer?.backgroundColor?.alpha == 0)
        let gap =
            (bar.convert(style.bounds, from: style).maxX + bar.convert(undo.bounds, from: undo).minX) / 2
        let hit = bar.hitTest(CGPoint(x: initial.minX + gap, y: initial.midY))
        precondition(hit != nil && !(hit is NSButton))
        hit?.mouseDown(with: event)
        precondition(editor.gesture == nil && editor.art?.rect == selection)
        for tool in Tool.allCases {
            let button = names["kiri.tool.\(tool)"]!
            precondition(button.sendAction(button.action, to: button.target))
            precondition(editor.tool == tool && bar.frame == initial)
            precondition(button.isAccessibilitySelected())
            precondition(names["kiri.action.color"]!.isEnabled == !tool.isMask)
            precondition(style.isEnabled == (tool != .redact))
            precondition(bar.styleMenu()!.items.allSatisfy {
                $0.isSeparatorItem || $0.image != nil && ($0.submenu != nil || $0.representedObject is Mosaic.Mode)
            })
        }
        let arrow = names["kiri.tool.arrow"]!
        let line = names["kiri.tool.line"]!
        precondition(arrow.sendAction(arrow.action, to: arrow.target))
        editor.apply(.arrow(.curve))
        editor.apply(.arrowheads(.both))
        precondition(line.sendAction(line.action, to: line.target))
        precondition(editor.tool == .line && editor.arrowStyle == .straight && editor.arrowheads == .none)
        precondition(line.isAccessibilitySelected() && !arrow.isAccessibilitySelected())
        editor.apply(.arrowheads(.start))
        precondition(editor.tool == .arrow && arrow.isAccessibilitySelected() && !line.isAccessibilitySelected())
        editor.apply(.arrowheads(.none))
        precondition(editor.tool == .line && line.isAccessibilitySelected())
        precondition(arrow.sendAction(arrow.action, to: arrow.target))
        precondition(editor.tool == .arrow && editor.arrowheads == .end)
        editor.pick(.box)
        let a = CGPoint(x: selection.minX + 20, y: selection.minY + 20)
        let b = CGPoint(x: selection.maxX - 20, y: selection.maxY - 20)
        editor.down(at: a)
        editor.drag(to: b)
        precondition(bar.isHidden)
        editor.up(at: b)
        precondition(!canvas.wantsUpdateLayer)
        precondition(editor.tool == .box && !bar.isHidden && bar.frame == initial)
        precondition(names["kiri.tool.box"]!.isAccessibilitySelected())
        precondition(undo.isEnabled && !redo.isEnabled && clear.isEnabled)
        precondition(undo.sendAction(undo.action, to: undo.target))
        precondition(canvas.wantsUpdateLayer)
        precondition(!undo.isEnabled && redo.isEnabled && !clear.isEnabled)
        precondition(redo.sendAction(redo.action, to: redo.target))
        precondition(editor.tool == .box && editor.art?.selection == nil)
        precondition(clear.sendAction(clear.action, to: clear.target))
        precondition(editor.art?.marks.isEmpty == true && undo.isEnabled)
        let low = CGRect(x: r.maxX - 210, y: r.maxY - 150, width: 210, height: 145)
        editor.select(low)
        precondition(bar.frame.maxY < low.minY - r.minY && bar.frame.maxX < r.width)
        editor.select(r)
        precondition(panel.canvas.bounds.contains(bar.frame))
        editor.art = nil
        editor.refresh()
        precondition(bar.isHidden && canvas.wantsUpdateLayer)
        print("Passed toolbar hit targets, actions, selection, drag stability and edge placement")
    }
}
