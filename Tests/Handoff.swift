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

        // Deliberately scale the image to a fractional size on a secondary display.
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

        // Do not change the system clipboard during the test.
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try CopiedPNG.write(image, to: board)
        let received = board.data(forType: .png)!
        precondition(NSBitmapImageRep(data: received)?.pixelsWide == 640)
        try CopiedPNG.write(image, to: board)
        board.clearContents()
        board.setString("New item", forType: .string)
        try await Task.sleep(for: .milliseconds(140))
        precondition(board.string(forType: .string) == "New item" && board.data(forType: .png) == nil)
        print(
            "Passed PNG handoff in both directions, fractional scaling, original retention, editing and private pasteboard"
        )
    }
}
