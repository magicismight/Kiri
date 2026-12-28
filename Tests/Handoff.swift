import AppKit

extension Smoke {
    @MainActor static func handoff() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.png")
        let annotated = dir.appendingPathComponent("review.png")
        let next = dir.appendingPathComponent("review annotated.png")
        let final = dir.appendingPathComponent("final.png")
        let input = try AgentCLI.readPNG(URL(fileURLWithPath: "docs/frame.png"))
        try await PNG.write(input.image, to: original)
        let initial = try Data(contentsOf: original)
        let first = try await AgentCLI.execute([
            "annotate", original.path, "--marks",
            #"[{"type":"rect","rect":[80,150,200,120],"color":"red","width":6}]"#, "-o", annotated.path,
        ])
        precondition(first["input"] as? String == original.path && first["path"] as? String == annotated.path)
        let agentResult = try Data(contentsOf: annotated)

        let viewport = CGRect(x: -754, y: 172, width: 754, height: 517)
        let editor = try Session(file: annotated, viewport: viewport)
        let panel = Overlay(display: editor.screens[0], session: editor)
        editor.panels = [panel]
        editor.refresh()
        let r = editor.art!.rect
        precondition(viewport.contains(r) && r.width < 640 && editor.targets.isEmpty)
        let bar = editor.bar.frame
        let scale = editor.screens[0].scale
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + x / scale, y: r.minY + y / scale)
        }
        editor.pick(.box)
        editor.color = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        editor.down(at: point(240, 300))
        editor.drag(to: point(360, 480))
        editor.up(at: point(360, 480))
        precondition(editor.bar.frame == bar && !editor.bar.isHidden)
        editor.undo()
        precondition(editor.art!.marks.isEmpty)
        editor.redo()
        let image = editor.art!.render(editor.screens, window: nil)!
        precondition(image.width == 640 && image.height == 640)
        try await PNG.write(image, to: next)
        editor.finish()
        _ = try await AgentCLI.execute([
            "annotate", next.path, "--marks",
            #"[{"type":"line","from":[300,500],"to":[500,500],"color":"white","width":8}]"#,
            "-o", final.path,
        ])
        let pixels = NSBitmapImageRep(cgImage: try AgentCLI.readPNG(final).image.convertedToSRGB())
        func rgb(_ x: Int, _ y: Int) -> NSColor { pixels.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)! }
        precondition(rgb(80, 210).redComponent > 0.85 && rgb(80, 210).blueComponent < 0.5)
        precondition(rgb(240, 380).greenComponent > 0.85 && rgb(240, 380).redComponent < 0.4)
        precondition(rgb(400, 500).redComponent > 0.9 && rgb(400, 500).greenComponent > 0.9)
        let oldInput = try Data(contentsOf: original)
        let oldReview = try Data(contentsOf: annotated)
        precondition(initial == oldInput && agentResult == oldReview)

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let crop = image.cropping(to: CGRect(x: 0, y: 0, width: 8, height: 8))!
        board.setData(PNG.encode(crop), forType: .png)
        Clipboard.copy(PNGExport { image }, to: board) { _ in }
        let generation = board.changeCount
        precondition(board.data(forType: .png) == PNG.encode(image))
        await Clipboard.pendingWrite(to: board)?.value
        precondition(board.changeCount == generation)
        let received = board.data(forType: .png)!
        precondition(NSBitmapImageRep(data: received)?.pixelsWide == 640)
        Clipboard.copy(PNGExport { image }, to: board) { outcome in
            guard case .superseded = outcome else { preconditionFailure() }
        }
        board.clearContents()
        board.setString("New item", forType: .string)
        await Clipboard.pendingWrite(to: board)?.value
        precondition(board.string(forType: .string) == "New item" && board.data(forType: .png) == nil)
        Clipboard.copy(PNGExport { image }, to: board) { _ in preconditionFailure() }
        let earlier = Clipboard.pendingWrite(to: board)!
        Clipboard.copy(PNGExport { crop }, to: board) { _ in }
        precondition(board.data(forType: .png) == PNG.encode(crop))
        await Clipboard.pendingWrite(to: board)?.value
        await earlier.value
        precondition(board.data(forType: .png) == PNG.encode(crop))
        print(
            "Passed PNG handoff in both directions, fractional scaling, original retention, editing and private pasteboard"
        )
    }
}
