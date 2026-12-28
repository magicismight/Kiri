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

    @MainActor static func draggedFile(from editor: SnapshotEditor) throws -> URL {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let button = editor.dragButton
        let item = try button.prepareDrag(at: .zero)!
        precondition(button.isDragging && board.writeObjects([item.item as! NSPasteboardWriting]))
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as! [URL]
        precondition(files.count == 1 && files[0].pathExtension == "png")
        let bytes = try Data(contentsOf: files[0])
        precondition(board.data(forType: .png) == bytes)
        return files[0]
    }

    @MainActor private static func exerciseSettledPreview(_ source: URL) async throws {
        let display = try AgentCLI.readPNG(source)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let session = Session([display])
        session.clipboard = board
        let overlay = Overlay(display: display, session: session)
        overlay.ignoresMouseEvents = true
        overlay.level = .normal
        overlay.alphaValue = 0
        session.panels = [overlay]
        overlay.orderBack(nil)
        defer { session.finish() }
        let generation = board.changeCount
        let crop = display.rect.insetBy(dx: 25, dy: 30)
        let corner = crop.handles[8]
        let center = crop.handles[4]
        session.down(at: crop.origin)
        session.drag(to: corner)
        precondition(session.previewPreparation == nil)
        session.up(at: corner)
        await session.previewPreparation?.value
        guard let window = session.preparedEditor, let first = session.preparedPreview else { preconditionFailure() }
        precondition(!window.isVisible && session.editor == nil && board.changeCount == generation)
        session.down(at: center)
        precondition(!session.bar.isHidden && session.gesture?.isDragging == false)
        let shifted = CGPoint(x: center.x + 8, y: center.y + 6)
        session.drag(to: shifted)
        precondition(session.bar.isHidden && session.gesture?.isDragging == true && session.previewPreparation == nil)
        session.up(at: shifted)
        session.down(at: session.art!.rect.handles[8])
        session.up(at: CGPoint(x: corner.x - 25, y: corner.y - 30))
        session.pick(.redact)
        let a = CGPoint(x: crop.minX + 40, y: crop.minY + 40)
        session.down(at: a)
        session.up(at: CGPoint(x: a.x + 40, y: a.y + 35))
        await session.previewPreparation?.value
        let result = session.preparedPreview!
        precondition(result.png !== first.png && result.matches(session.art!))
        precondition(window === session.preparedEditor && !window.isVisible)
        let expected = PNG.encode(session.art!.render([display], window: nil)!)!
        precondition(result.png.readyData == expected)
        let app = App.shared
        app.session = session
        for _ in 0..<3 { app.start() }
        precondition(app.session === session && session.panels == [overlay] && !session.finished)
        precondition(result.matches(session.art!) && board.changeCount == generation)
        session.down(at: center)
        session.up(at: center)
        precondition(!session.bar.isHidden && session.previewPreparation == nil && board.changeCount == generation)
        session.down(at: center, clicks: 2)
        precondition(session.editor === window && window.copied?.png === result.png)
        precondition(session.preparedEditor == nil && session.preparedPreview == nil)
        precondition(board.data(forType: .png) == expected)
        await Clipboard.pendingWrite(to: board)?.value
        let copied = board.changeCount
        app.start()
        precondition(app.session === session && session.editor === window && !session.finished)
        precondition(board.changeCount == copied)
        print("Passed settled crop preparation, pan, resize, redaction, immediate paste and repeated shortcuts")
    }

    @MainActor static func exercisePreview() async throws {
        let board = NSPasteboard.withUniqueName()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer {
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: dir)
        }
        let source = dir.appendingPathComponent("input.png")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "docs/frame.png"), to: source)
        try await exerciseEditLink(source)
        try await exerciseSettledPreview(source)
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
        let app = App.shared
        precondition(app.applicationShouldTerminate(NSApp) == .terminateNow)
        app.busy = true
        precondition(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        app.busy = false
        app.session = s
        precondition(app.applicationShouldTerminate(NSApp) == .terminateCancel)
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
        let prepared = s.preparedPreview!.png
        let before = s.art!
        let expected = PNG.encode(before.render(s.screens, window: nil)!)!
        s.down(at: center, clicks: 2)
        s.up(at: center)
        let preview = s.editor!
        precondition(preview.copied?.png === prepared && s.preparedPreview == nil)
        precondition(board.data(forType: .png) == expected)
        precondition(app.applicationShouldTerminate(NSApp) == .terminateCancel)
        precondition(preview.isVisible && s.panels.count == 1 && !s.bar.isHidden)
        precondition(preview.copied != nil && preview.copied?.outcome == nil)
        await Clipboard.pendingWrite(to: board)?.value
        guard case .copied(let copiedAt) = preview.copied?.outcome, copiedAt == board.changeCount else {
            preconditionFailure()
        }
        precondition(board.data(forType: .png) == expected)
        precondition(s.art?.marks == before.marks && s.art?.rect == before.rect)
        s.undo()
        precondition(s.art?.marks.isEmpty == true)
        s.redo()
        s.down(at: center, clicks: 2)
        precondition(s.editor === preview && preview.isVisible)
        press("kiri.preview.cancel", in: preview)
        await Clipboard.pendingWrite(to: board)?.value
        precondition(app.applicationShouldTerminate(NSApp) == .terminateNow)
        precondition(s.finished && s.editor == nil && board.data(forType: .png) == expected)

        let next = try editor()
        next.down(at: center, clicks: 2)
        await Clipboard.pendingWrite(to: board)?.value
        let result = board.data(forType: .png)!
        let panel = next.editor!
        board.clearContents()
        board.setString("New clipboard item", forType: .string)
        let cancelled = try draggedFile(from: panel)
        let cached = try Data(contentsOf: cancelled)
        precondition(cached == result && cancelled.lastPathComponent == next.pngFilename)
        panel.cancelOperation(nil)
        precondition(!next.finished)
        panel.dragButton.finishDrag([])
        precondition(!FileManager.default.fileExists(atPath: cancelled.deletingLastPathComponent().path))
        await panel.save(to: target)
        let saved = try Data(contentsOf: target)
        let retained = try Data(contentsOf: source)
        precondition(next.finished && saved == result && original == retained)
        precondition(
            board.string(forType: .string) == "New clipboard item" && board.data(forType: .png) == nil)
        let changed = try editor()
        changed.down(at: center)
        changed.up(at: center)
        let stale = changed.preparedPreview!.png
        let adjusted = r.insetBy(dx: 2, dy: 2)
        changed.change(Artwork(rect: adjusted))
        changed.down(at: center, clicks: 2)
        precondition(changed.editor?.copied?.png !== stale)
        await Clipboard.pendingWrite(to: board)?.value
        let firstCopy = board.data(forType: .png)!
        precondition(firstCopy == PNG.encode(changed.art!.render(changed.screens, window: nil)!)!)
        changed.down(at: adjusted.origin)
        let midCrop = try changed.editor!.dragButton.prepareDrag(at: .zero)
        precondition(midCrop == nil)
        changed.up(at: a)
        changed.pick(.box)
        changed.down(at: center)
        changed.up(at: b)
        let edited = PNG.encode(changed.art!.render(changed.screens, window: nil)!)!
        precondition(firstCopy != edited && changed.art!.rect != adjusted && changed.art!.marks.count == 1)
        let count = board.changeCount
        let dragged = try draggedFile(from: changed.editor!)
        defer { try? FileManager.default.removeItem(at: dragged.deletingLastPathComponent()) }
        changed.editor!.dragButton.finishDrag(.copy)
        precondition(changed.editor!.isVisible && !changed.finished && board.changeCount == count)
        let revised = dir.appendingPathComponent("revised.png")
        await changed.editor!.save(to: revised)
        let savedEdits = try Data(contentsOf: revised)
        let received = try Data(contentsOf: dragged)
        precondition(changed.finished && received == edited && savedEdits == edited)
        precondition(board.data(forType: .png) == firstCopy)
        let last = try editor()
        last.down(at: center, clicks: 2)
        last.editor!.close()
        await Clipboard.pendingWrite(to: board)?.value
        precondition(last.finished && last.editor == nil && board.data(forType: .png) == result)
        let file = try Session(file: source, viewport: viewport)
        file.clipboard = board
        let changeCount = board.changeCount
        file.show(on: NSScreen.main)
        precondition(file.panels.count == 1 && file.editor?.isVisible == true)
        precondition(file.editor?.sourceBounds == file.art?.rect && board.changeCount == changeCount)
        file.pick(.text)
        file.down(at: center)
        file.field!.stringValue = "Draft"
        file.field!.currentEditor()?.string = "Draft"
        let withText = try draggedFile(from: file.editor!)
        let textBytes = try Data(contentsOf: withText)
        file.editor!.dragButton.finishDrag([])
        precondition(file.field == nil && file.art?.marks.last?.text == "Draft")
        precondition(textBytes == PNG.encode(file.art!.render(file.screens, window: nil)!))
        let unchanged = try Data(contentsOf: source)
        precondition(unchanged == original && board.changeCount == changeCount)
        file.finish()
        print("Passed preview PNG file drag, cancellation, delayed reading, edits and pending text")

        let masked = try editor()
        masked.down(at: center)
        masked.up(at: center)
        let unmasked = masked.preparedPreview!.png
        masked.pick(.redact)
        masked.down(at: a)
        masked.up(at: CGPoint(x: a.x + 100, y: a.y + 40))
        masked.down(at: center, clicks: 2)
        let review = masked.editor!
        precondition(review.copied?.png !== unmasked)
        await Clipboard.pendingWrite(to: board)?.value
        let redacted = board.data(forType: .png)!
        precondition(redacted == PNG.encode(masked.art!.render(masked.screens, window: nil)!))
        masked.pick(.mosaic)
        masked.down(at: center)
        masked.up(at: b)
        let finalPNG = PNG.encode(masked.art!.render(masked.screens, window: nil)!)!
        precondition(redacted != finalPNG && masked.art?.marks.count == 2)
        let drop = try draggedFile(from: review)
        let dropBytes = try Data(contentsOf: drop)
        review.dragButton.finishDrag([])
        precondition(dropBytes == finalPNG && board.data(forType: .png) == redacted)
        review.copySelection()
        await Clipboard.pendingWrite(to: board)?.value
        let destination = dir.appendingPathComponent("masked.png")
        await review.save(to: destination)
        let output = try Data(contentsOf: destination)
        precondition(output == finalPNG && board.data(forType: .png) == finalPNG)
        print("Passed redacted double-click, mosaic preview edits and identical drag, clipboard and file output")
        try await exerciseSnapshotEditor(board: board)
        print("Passed double-click export, edit, undo, cancel, save, close and clipboard isolation")
    }
}
