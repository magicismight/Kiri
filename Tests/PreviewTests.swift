import AppKit

extension Smoke {
    @MainActor static func press(_ identifier: String, in window: NSWindow) {
        func find(_ v: NSView) -> NSButton? {
            if let b = v as? NSButton, b.accessibilityIdentifier() == identifier {
                return b
            }
            for child in v.subviews {
                if let b = find(child) { return b }
            }
            return nil
        }
        let button = find(window.contentView!)!
        precondition(button.sendAction(button.action, to: button.target))
    }

    // Use an isolated pasteboard and a fixture. This never copies the user's screen.
    @MainActor static func exercisePreview() async throws {
        let board = NSPasteboard.withUniqueName()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer {
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: dir)
        }
        let source = dir.appendingPathComponent("input.png")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "site/frame.png"), to: source)
        let original = try Data(contentsOf: source)
        let target = dir.appendingPathComponent("output.png")
        let viewport = CGRect(x: 55, y: 60, width: 754, height: 517)
        func editor() throws -> Session {
            let session = try Session(file: source, viewport: viewport)
            session.clipboard = board
            let overlay = Overlay(display: session.screens[0], session: session)
            overlay.ignoresMouseEvents = true
            overlay.level = .normal
            session.panels = [overlay]
            session.refresh()
            return session
        }
        let s = try editor()
        let r = s.art!.rect
        let center = CGPoint(x: r.midX, y: r.midY)
        let a = CGPoint(x: r.minX + 24, y: r.minY + 24)
        let b = CGPoint(x: r.maxX - 24, y: r.maxY - 24)
        s.pick(.box)
        s.down(at: a)
        s.up(at: b)
        precondition(s.art?.marks.count == 1)
        s.down(at: center)
        s.up(at: center)
        precondition(s.preview == nil && board.data(forType: .png) == nil)
        let before = s.art!
        let expected = PNG.encode(before.render(s.screens, window: nil)!)!
        s.down(at: center, clicks: 2)
        s.up(at: center)
        let preview = s.preview!
        precondition(preview.isVisible && s.panels.allSatisfy { !$0.isVisible })
        precondition(board.data(forType: .png) == expected)
        press("kiri.preview.edit", in: preview)
        precondition(s.preview == nil && !s.finished && s.panels.allSatisfy { $0.isVisible })
        precondition(s.art?.marks == before.marks && s.art?.rect == before.rect)
        s.undo()
        precondition(s.art?.marks.isEmpty == true)
        s.redo()
        s.down(at: center, clicks: 2)
        press("kiri.preview.cancel", in: s.preview!)
        precondition(s.finished && s.preview == nil && board.data(forType: .png) == expected)

        let next = try editor()
        next.down(at: center, clicks: 2)
        let result = board.data(forType: .png)!
        let panel = next.preview!
        board.clearContents()
        board.setString("New clipboard item", forType: .string)
        await panel.save(to: target)
        let saved = try Data(contentsOf: target)
        let retained = try Data(contentsOf: source)
        precondition(next.finished && saved == result && original == retained)
        precondition(
            board.string(forType: .string) == "New clipboard item" && board.data(forType: .png) == nil)
        let last = try editor()
        last.down(at: center, clicks: 2)
        last.preview!.close()
        precondition(last.finished && last.preview == nil && board.data(forType: .png) == result)
        let file = try Session(file: source, viewport: viewport)
        file.clipboard = board
        let changeCount = board.changeCount
        file.show(on: NSScreen.main)
        precondition(file.panels.count == 1 && file.editor?.isVisible == true)
        precondition(file.editor?.sourceBounds == file.art?.rect && board.changeCount == changeCount)
        file.finish()
        try exerciseSnapshotEditor(board: board)
        print("Passed double-click export, edit, undo, cancel, save, close and clipboard isolation")
    }
}
