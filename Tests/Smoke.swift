import AppKit

@main struct Smoke {
    @MainActor static func main() throws {
        if CommandLine.arguments.dropFirst().first == "--cli" {
            Task { await AgentCLI.run(Array(CommandLine.arguments.dropFirst(2))) }
            CFRunLoopRun()
            return
        }
        _ = NSApplication.shared
        try exerciseDiscovery()
        try exerciseSkillRegistration()
        try exerciseConfiguration()
        try exerciseDocuments()
        exerciseReleases()
        if CommandLine.arguments.contains("--agent") || CommandLine.arguments.contains("--handoff")
            || CommandLine.arguments.contains("--review")
        {
            NSApp.setActivationPolicy(.accessory)
            Task { @MainActor in
                do {
                    if CommandLine.arguments.contains("--review") {
                        await exerciseUpdateChecks()
                        try await exercisePreview()
                    } else if CommandLine.arguments.contains("--handoff") {
                        try await handoff()
                    } else {
                        try await exerciseAgent()
                    }
                    exit(0)
                } catch {
                    print("Agent test failed", error)
                    exit(1)
                }
            }
            NSApp.run()
            return
        }
        if CommandLine.arguments.contains("--permission") {
            NSApp.setActivationPolicy(.accessory)
            Task { @MainActor in
                try await permissionFlow()
                exit(0)
            }
            NSApp.run()
            return
        }
        func check(_ image: CGImage, _ x: Int, _ y: Int, _ channel: Int) {
            let bitmap = NSBitmapImageRep(cgImage: image.convertedToSRGB())
            let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            let components = [color.redComponent, color.greenComponent, color.blueComponent]
            precondition(
                components[channel] > 0.85 && components[(channel + 1) % 3] < 0.25,
                "Unexpected pixel \(x) \(y) \(color)")
        }
        let ctx = CGContext(
            data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.blue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 500))
        ctx.setFillColor(NSColor.red.cgColor)
        ctx.fill(CGRect(x: 0, y: 500, width: 1600, height: 500))
        let screen = Display(
            rect: CGRect(x: -800, y: -50, width: 800, height: 500), scale: 2, image: ctx.makeImage()!)
        try exerciseLanguages(screen)
        let other = Display(rect: CGRect(x: 0, y: 0, width: 800, height: 500), scale: 2, image: ctx.makeImage()!)
        let selection = CGRect(x: -300, y: 100, width: 200, height: 180)
        var art = Artwork(rect: selection)
        let crop = art.render([screen], window: nil)!
        precondition(crop.width == 400 && crop.height == 360)
        check(crop, 20, 10, 0)
        check(crop, 20, 300, 2)
        art.marks = [
            Mark(
                tool: .box, color: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), width: 5, fontSize: 24,
                points: [CGPoint(x: -280, y: 110), CGPoint(x: -160, y: 170)])
        ]
        let marked = art.render([screen], window: nil)!
        check(marked, 80, 20, 1)
        check(marked, 20, 10, 0)
        check(marked, 20, 300, 2)
        art.rect.size.width = 440
        let stitched = art.render([screen, other], window: nil)!
        precondition(stitched.width == 880)
        check(stitched, 640, 240, 0)
        check(stitched, 520, 240, 2)
        precondition(selection.flip(500).flip(500) == selection)
        precondition(
            selection.resized(at: 1, to: CGPoint(x: -120, y: 160))
                == CGRect(x: -300, y: 160, width: 200, height: 120))
        exerciseToolbar(screen)
        exerciseRepeatedDrawing(screen)
        exerciseSelectAll(screen, other)
        try exerciseMasks(screen, other)
        try exerciseMosaicBrush()
        try exerciseLineStyles(screen)
        let s = Session([screen, other])
        s.select(selection)
        s.change(art)
        s.clear()
        precondition(s.art?.marks.count == 0)
        s.undo()
        precondition(s.art?.marks.count == 1)
        s.redo()
        precondition(s.art?.marks.count == 0)
        s.undo()
        s.undo()
        precondition(s.art?.rect == selection)
        let shortcutEvent = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control, .command], timestamp: 0, windowNumber: 0,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        precondition(Shortcut.from(shortcutEvent) == .standard)
        let settings = SettingsPanel()
        let standardHeight = settings.frame.height
        let controls = settings.contentView!.subviews
        let capture = controls.first { $0.accessibilityIdentifier() == "kiri.capture.now" } as! NSButton
        precondition(capture.action == #selector(SettingsPanel.shoot) && capture.keyEquivalent == "\r")
        precondition(!controls.contains { $0.accessibilityIdentifier() == "kiri.open" })
        func checkStartupPanel() {
            for name in ["running", "close"] {
                let label = controls.first { $0.accessibilityIdentifier() == "kiri.status.\(name)" } as! NSTextField
                precondition(!label.isHidden && label.intrinsicContentSize.width > 0)
                precondition(label.intrinsicContentSize.width <= label.frame.width)
                precondition(settings.contentView!.bounds.contains(label.frame))
                precondition(!controls.contains { $0 !== label && !$0.isHidden && $0.frame.intersects(label.frame) })
            }
            precondition(capture.frame.minY > settings.record.frame.maxY)
            precondition(settings.detail.isHidden || settings.record.frame.minY >= settings.detail.frame.maxY)
        }
        func visibleLink(_ name: String) -> Bool {
            settings.contentView!.subviews.contains {
                $0.accessibilityIdentifier() == "kiri.shortcut.\(name)" && !$0.isHidden
            }
        }
        precondition(!visibleLink("keyboard") && settings.retry.isHidden)
        checkStartupPanel()
        settings.update(conflict: .standard)
        checkStartupPanel()
        precondition(visibleLink("keyboard") && !settings.retry.isHidden && settings.frame.height > standardHeight)
        settings.begin()
        checkStartupPanel()
        precondition(!visibleLink("keyboard") && settings.retry.isHidden)
        settings.update(conflict: nil)
        checkStartupPanel()
        precondition(settings.frame.height == standardHeight && settings.detail.isHidden)
        let permission = PermissionPanel()
        let overlay = Overlay(display: screen, session: s)
        s.panels = [overlay]
        let segment = Mark(
            tool: .arrow, color: .blue, width: 4, fontSize: 18,
            points: [CGPoint(x: -280, y: 150), CGPoint(x: -120, y: 150)], text: "Label")
        s.put(segment)
        let label = s.art!.selected!
        let x = Int((label.labelRect.minX + 3 - selection.minX) * 2)
        let y = Int((segment.points[0].y - selection.minY) * 2)
        let transparent = s.art!.render(s.screens, window: nil)!
        precondition(label.labelBackground == nil)
        check(transparent, x, y, 0)
        check(transparent, x - 16, y, 2)
        s.apply(.labelBackground(.green))
        let filled = s.art!.selected!
        precondition(filled.color == label.color && filled.labelRect == label.labelRect)
        check(s.art!.render(s.screens, window: nil)!, x, y, 1)
        s.undo()
        precondition(s.art!.selected == label)
        s.redo()
        precondition(s.art!.selected == filled)
        s.apply(.labelBackground(nil))
        precondition(
            s.art!.render(s.screens, window: nil)!.dataProvider!.data! as Data == transparent.dataProvider!.data!
                as Data)
        s.select(CGRect(x: -705, y: 36, width: 620, height: 260))
        try exerciseSelection(s)
        if CommandLine.arguments.contains("--preview") {
            for (name, view) in [
                ("permission", permission.contentView!), ("overlay", overlay.canvas), ("settings", settings.contentView!),
            ] {
                view.layoutSubtreeIfNeeded()
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                if view === overlay.canvas, let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext {
                    context.setBlendMode(.destinationOver)
                    context.draw(screen.image, in: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh))
                }
                try rep.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: ".build/\(name).png"))
            }
        }
        print(
            "Passed crop, placement, 2× export, stitched displays, resize, undo/redo, native views, mark editing, connectors, line adjustments and label backgrounds"
        )
    }
    @MainActor static func permissionFlow() async throws {
        var allowed = false
        var checks = 0
        var trials = 0
        let panel = PermissionPanel(hasAccess: {
            checks += 1
            return allowed
        })
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.onTrial = { trials += 1 }
        panel.present(retry: true)
        panel.dismissIfGranted()
        precondition(panel.isVisible && checks == 1)
        press("kiri.permission.test", in: panel)
        precondition(trials == 1)
        allowed = true
        for _ in 0..<30 where panel.isVisible {
            try await Task.sleep(for: .milliseconds(100))
        }
        precondition(!panel.isVisible && trials == 1)
        let n = checks
        try await Task.sleep(for: .milliseconds(1100))
        precondition(checks == n)
        panel.present()
        panel.dismissIfGranted()
        precondition(!panel.isVisible)
        print("Passed denied, trial, simulated grant, automatic dismissal, idle stop and focus refresh")
    }

    @MainActor static func exerciseSelection(_ s: Session) throws {
        func drag(_ a: CGPoint, _ b: CGPoint) {
            s.down(at: a)
            s.drag(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
            s.up(at: b)
        }
        func enter(_ text: String) {
            let field = s.field!
            if let editor = field.currentEditor() { editor.string = text } else { field.stringValue = text }
            s.commitText()
        }

        let frame = s.art!.rect
        s.pick(.box)
        let a = CGPoint(x: -340, y: 135)
        let b = CGPoint(x: -190, y: 230)
        drag(a, b)
        precondition(s.tool == .box && s.art?.selection == nil)
        s.pick(.select)
        drag(a, a)
        let box = s.art!.selected!
        precondition(box.tool == .box)
        let corner = box.outerBounds.insetBy(dx: -4, dy: -4).origin
        drag(corner, CGPoint(x: corner.x - 10, y: corner.y))
        precondition(s.art!.selected!.bounds.minX == a.x - 10)
        s.undo()
        precondition(s.art!.selected == box)

        let p = CGPoint(x: -600, y: 95)
        s.pick(.text)
        s.down(at: p)
        enter("Kiri")
        precondition(s.art!.selected?.text == "Kiri" && s.tool == .select)
        s.apply(.border(.black))
        s.apply(.color(.white))
        s.apply(.borderWidth(4))
        s.apply(.fontSize(28))
        let label = s.art!.selected!
        precondition(label.color == .white && label.border == .black && label.width == 4 && label.fontSize == 28)
        precondition(s.art!.marks.first == box)
        let target = Side.left.point(on: box.outerBounds)
        for side in Side.allCases {
            let port = side.point(on: label.outerBounds, outset: 4)
            drag(port, target)
            let line = s.art!.selected!
            precondition(line.tool == .arrow && s.tool == .select)
            precondition(line.start == Connection(id: label.id, side: side))
            precondition(line.end == Connection(id: box.id, side: .left))
            precondition(line.points == [side.point(on: label.outerBounds), target])
            s.undo()
            precondition(s.art!.selected == label)
        }
        drag(Side.right.point(on: label.outerBounds), target)
        s.apply(.arrow(.elbow))
        let arrow = s.art!.selected!
        let mid = CGPoint(x: (arrow.points[0].x + target.x) / 2, y: (arrow.points[0].y + target.y) / 2)
        precondition(arrow.contains(mid))
        let inner = CGPoint(x: mid.x, y: mid.y + 15)
        drag(inner, CGPoint(x: inner.x + 36, y: inner.y + 10))
        let bent = s.art!.selected!
        precondition(bent.bend == CGSize(width: 36, height: 0) && bent.points == arrow.points)
        precondition(bent.start == arrow.start && bent.end == arrow.end)
        s.undo()
        precondition(s.art!.selected == arrow)
        s.down(at: mid, clicks: 2)
        enter("Link")
        let connected = s.art!.selected!
        precondition(connected.start == arrow.start && connected.end == arrow.end)
        precondition(!connected.labelRect.contains(connected.bendControl!))
        let boxCenter = CGPoint(x: box.bounds.midX, y: box.bounds.midY)
        drag(boxCenter, CGPoint(x: boxCenter.x + 32, y: boxCenter.y))
        let followed = s.art!.marks.last!
        precondition(followed.labelRect != connected.labelRect && followed.end == connected.end)
        s.undo()
        precondition(s.art!.marks.last == connected)
        s.undo()
        precondition(s.art!.selected == arrow)
        s.apply(.arrow(.curve))
        precondition(s.art!.selected!.contains(mid))
        s.undo()
        precondition(s.art!.selected == arrow)
        drag(target, CGPoint(x: -390, y: 240))
        precondition(s.art!.selected?.end == nil)
        s.undo()
        precondition(s.art!.selected == arrow)
        let center = CGPoint(x: label.bounds.midX, y: label.bounds.midY)
        drag(center, CGPoint(x: center.x, y: center.y + 20))
        precondition(s.art!.rect == frame)
        precondition(s.art!.marks.last!.points[0].y == arrow.points[0].y + 20)
        s.undo()
        s.down(at: center, clicks: 2)
        enter("Edited text")
        precondition(s.art!.marks.count == 3 && s.art!.selected!.id == label.id)
        precondition(s.art!.marks.last!.points[0] == Side.right.point(on: s.art!.selected!.outerBounds))
        s.deleteSelection()
        precondition(s.art!.marks.count == 2 && s.art!.marks.last!.start == nil)
        s.undo()
        precondition(s.art!.marks.last!.start == arrow.start)
        s.redo()
        s.undo()

        var copy = s.art!
        let selected = copy.render(s.screens, window: nil)!
        copy.selection = nil
        let exported = copy.render(s.screens, window: nil)!
        precondition(selected.dataProvider!.data! as Data == exported.dataProvider!.data! as Data)
        s.pick(.pen)
        let ink = CGPoint(x: -630, y: 220)
        drag(ink, CGPoint(x: -490, y: 258))
        precondition(s.tool == .pen && s.art?.selection == nil)
        s.pick(.select)
        drag(ink, ink)
        precondition(s.art!.selected?.tool == .pen)
        s.apply(.width(8))
        precondition(s.art!.selected?.width == 8 && s.art!.marks.first == box)

        s.select(frame)
        func press(_ key: String, _ code: UInt16) {
            let e = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                keyCode: code)!
            precondition(s.key(e))
        }
        press("l", 37)
        let start = CGPoint(x: -625, y: 95)
        let end = CGPoint(x: -215, y: 235)
        drag(start, end)
        let plain = s.art!.marks.last!
        precondition(plain.tool == .line && plain.arrowheads == .none && s.tool == .line)
        func hasLabelBackground() -> Bool {
            s.bar.styleMenu()!.items.compactMap(\.submenu).flatMap(\.items).contains {
                $0.representedObject as? Format == .labelBackground(nil)
            }
        }
        precondition(!hasLabelBackground())
        let at = LineRoute(plain).point(at: 0.3)
        s.pick(.select)
        drag(at, at)
        s.down(at: at, clicks: 2)
        precondition(s.typing?.id == plain.id && s.field?.alignment == .center)
        enter("Note")
        let labeled = s.art!.selected!
        precondition(labeled.labelBackground == nil && hasLabelBackground())
        precondition(labeled.id == plain.id && labeled.text == "Note" && s.art!.marks.count == 1)
        precondition(labeled.labelRect.contains(at) && abs(labeled.labelFraction - 0.3) < 0.001)
        precondition(s.art!.hit(labeled.labelRect.origin)?.id == plain.id)
        s.undo()
        precondition(s.art!.selected == plain)
        s.redo()
        precondition(s.art!.selected == labeled)
        s.apply(.arrowheads(.end))
        s.apply(.fontSize(18))
        let withTip = s.art!.selected!
        precondition(withTip.arrowheads == .end && withTip.text == "Note" && withTip.fontSize == 18)
        drag(at, LineRoute(withTip).point(at: 0.7))
        let movedText = s.art!.selected!
        precondition(abs(movedText.labelFraction - 0.7) < 0.001 && movedText.points == plain.points)
        drag(at, CGPoint(x: at.x + 10, y: at.y + 10))
        let movedLine = s.art!.selected!
        precondition(movedLine.labelRect == movedText.labelRect.offsetBy(dx: 10, dy: 10))
        s.undo()
        drag(end, start)
        precondition(s.art!.selected == movedText)
        let newEnd = CGPoint(x: -185, y: 245)
        drag(end, newEnd)
        let extended = s.art!.selected!
        precondition(extended.points == [start, newEnd] && extended.labelFraction == movedText.labelFraction)
        precondition(extended.labelRect.contains(LineRoute(extended).point(at: 0.7)))
        s.apply(.arrow(.elbow))
        let elbow = s.art!.selected!
        let handle = elbow.bendControl!
        drag(handle, CGPoint(x: handle.x + 40, y: handle.y))
        precondition(s.art!.selected!.bend.width == 40 && s.art!.selected!.points == extended.points)
        s.apply(.arrow(.curve))
        let curve = s.art!.selected!
        precondition(curve.bend == .zero)
        let control = curve.bendControl!
        let adjusted = CGPoint(x: control.x - 12, y: control.y - 43)
        drag(control, adjusted)
        let curved = s.art!.selected!
        precondition(curved.bendControl!.distance(to: adjusted) < 0.01 && curved.points == extended.points)
        precondition(curved.contains(adjusted) && curved.text == "Note")
        s.undo()
        precondition(s.art!.selected == curve)
        s.redo()
        let textPoint = LineRoute(curved).point(at: curved.labelFraction)
        s.down(at: textPoint, clicks: 2)
        press("\u{1b}", 53)
        precondition(s.field == nil && s.art!.selected == curved)
        s.down(at: textPoint, clicks: 2)
        enter("New label")
        precondition(s.art!.selected!.text == "New label" && s.art!.marks.count == 1)
        s.apply(.labelBackground(.black))
        s.down(at: textPoint, clicks: 2)
        enter("Updated")
        precondition(s.art!.selected!.labelBackground == .black)
        let withLabel = s.art!.render(s.screens, window: nil)!
        s.down(at: textPoint, clicks: 2)
        enter("")
        precondition(s.art!.selected!.text.isEmpty && s.art!.selected!.id == plain.id)
        precondition(s.art!.selected!.labelBackground == nil && !hasLabelBackground())
        let withoutLabel = s.art!.render(s.screens, window: nil)!
        precondition(withLabel.dataProvider!.data! as Data != withoutLabel.dataProvider!.data! as Data)
        s.undo()
        precondition(s.art!.selected!.text == "Updated" && s.art!.selected!.labelBackground == .black)
        press("a", 0)
        precondition(s.arrowheads == .end)
        s.select(frame)
        press("l", 37)
        s.down(at: start)
        s.up(at: CGPoint(x: -400, y: 126), shift: true)
        press("v", 9)
        drag(start, start)
        let horizontal = s.art!.selected!
        precondition(horizontal.points[1] == CGPoint(x: -400, y: start.y))
        s.down(at: horizontal.points[1])
        s.up(at: CGPoint(x: -488, y: 237), shift: true)
        let diagonal = s.art!.selected!.points[1]
        precondition(diagonal.x - start.x == diagonal.y - start.y)
        s.down(at: diagonal)
        s.up(at: CGPoint(x: start.x + 3, y: start.y + 23), shift: true)
        let vertical = s.art!.selected!
        precondition(vertical.points[1].x == start.x)
        s.down(at: LineRoute(vertical).point(at: 0.5), clicks: 2)
        enter("Short")
        let short = s.art!.selected!
        precondition(!short.points.contains(where: short.labelRect.contains))
        var edge = short
        edge.points = [
            CGPoint(x: frame.minX + 5, y: frame.minY + 8), CGPoint(x: frame.minX + 31, y: frame.minY + 8),
        ]
        s.put(edge)
        let placed = s.art!.selected!
        precondition(frame.contains(placed.labelRect) && placed.labelRect.minY > edge.points[0].y)
    }

}

extension CGImage {
    func convertedToSRGB() -> CGImage {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }
}
