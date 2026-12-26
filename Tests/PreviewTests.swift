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
        precondition(s.editor == nil && board.data(forType: .png) == nil)
        let before = s.art!
        let expected = PNG.encode(before.render(s.screens, window: nil)!)!
        s.down(at: center, clicks: 2)
        s.up(at: center)
        let preview = s.editor!
        precondition(preview.isVisible && s.panels.count == 1 && !s.bar.isHidden)
        precondition(board.data(forType: .png) == expected)
        precondition(s.art?.marks == before.marks && s.art?.rect == before.rect)
        s.undo()
        precondition(s.art?.marks.isEmpty == true)
        s.redo()
        s.down(at: center, clicks: 2)
        precondition(s.editor === preview && preview.isVisible)
        press("kiri.preview.cancel", in: preview)
        precondition(s.finished && s.editor == nil && board.data(forType: .png) == expected)

        let next = try editor()
        next.down(at: center, clicks: 2)
        let result = board.data(forType: .png)!
        let panel = next.editor!
        board.clearContents()
        board.setString("New clipboard item", forType: .string)
        await panel.save(to: target)
        let saved = try Data(contentsOf: target)
        let retained = try Data(contentsOf: source)
        precondition(next.finished && saved == result && original == retained)
        precondition(
            board.string(forType: .string) == "New clipboard item" && board.data(forType: .png) == nil)
        // Saving after a crop and a new annotation must export the visible edits
        // without replacing the image that was copied on double-click.
        let changed = try editor()
        changed.down(at: center, clicks: 2)
        let firstCopy = board.data(forType: .png)!
        changed.down(at: r.origin)
        changed.up(at: a)
        changed.pick(.box)
        changed.down(at: center)
        changed.up(at: b)
        let edited = PNG.encode(changed.art!.render(changed.screens, window: nil)!)!
        precondition(firstCopy != edited && changed.art!.rect != r && changed.art!.marks.count == 1)
        let revised = dir.appendingPathComponent("revised.png")
        await changed.editor!.save(to: revised)
        let savedEdits = try Data(contentsOf: revised)
        precondition(changed.finished && savedEdits == edited && board.data(forType: .png) == firstCopy)
        let last = try editor()
        last.down(at: center, clicks: 2)
        last.editor!.close()
        precondition(last.finished && last.editor == nil && board.data(forType: .png) == result)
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
