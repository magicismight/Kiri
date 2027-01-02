import AppKit

extension Smoke {
    @MainActor static func exerciseEditLink(_ input: URL) async throws {
        let app = App.shared
        let serial = NSPasteboard.general.changeCount
        let result = try await AgentCLI.execute([
            "annotate", input.path, "--format", "kiri", "--marks",
            #"[{"type":"rect","rect":[20,20,140,80]},{"type":"line","from":[40,160],"to":[210,160]},{"type":"arrow","from":[240,320],"to":[400,400]}]"#,
        ])
        let file = URL(fileURLWithPath: result["path"] as! String)
        defer { try? FileManager.default.removeItem(at: file) }
        let preview = file.appendingPathComponent("preview.png")
        let marked = try Data(contentsOf: preview)
        try FileManager.default.removeItem(at: preview)
        let link = URL(string: result["editURL"] as! String)!
        precondition(app.session == nil && NSPasteboard.general.changeCount == serial)
        app.application(NSApp, open: [link])
        app.application(NSApp, open: [link])
        while app.busy { try await Task.sleep(for: .milliseconds(10)) }
        let session = app.session!
        defer { session.finish() }
        let editor = session.editor!
        precondition(editor.isVisible && editor.copied == nil && session.panels.count == 1)
        precondition(session.art?.marks.count == 3 && session.art?.selection == nil && session.past.isEmpty)
        let initial = PNG.encode(session.art!.render(session.screens, window: nil)!)!
        precondition(initial == marked)
        let line = session.art!.marks[1]
        precondition(line.tool == .line && line.arrowheads == .none && line.arrowStyle == .straight)
        let middle = CGPoint(x: 125, y: 160)
        session.down(at: middle)
        session.up(at: middle)
        session.down(at: line.points[1])
        session.up(at: CGPoint(x: 250, y: 161), shift: true)
        precondition(session.art?.selected?.points.last == CGPoint(x: 250, y: 160))
        session.undo()
        precondition(session.art?.selected == line)
        session.down(at: CGPoint(x: 400, y: 400))
        session.drag(to: CGPoint(x: 460, y: 420))
        session.up(at: CGPoint(x: 460, y: 420))
        precondition(session.art?.marks.last?.points.last == CGPoint(x: 460, y: 420))
        app.application(NSApp, open: [link])
        precondition(app.session === session && session.editor === editor)
        let drag = try draggedFile(from: editor)
        let edited = try Data(contentsOf: drag)
        editor.dragButton.finishDrag([])
        precondition(edited != marked && edited == PNG.encode(session.art!.render(session.screens, window: nil)!))
        session.undo()
        precondition(PNG.encode(session.art!.render(session.screens, window: nil)!) == marked)
        let doc = try KiriDocument(opening: file)
        precondition(doc.revision == result["revision"] as? String && NSPasteboard.general.changeCount == serial)
        print("Passed silent handoff, URL reopen, editable line and arrow, PNG drag and undo")
    }
}
