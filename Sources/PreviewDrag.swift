import AppKit

// Promised types let the drag begin before PNG encoding finishes.
private final class DraggedPNG: NSObject, NSPasteboardWriting {
    let png: PNGExport
    let url: URL

    init(_ png: PNGExport, url: URL) {
        self.png = png
        self.url = url
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.fileURL, .png] }
    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard)
        -> NSPasteboard.WritingOptions
    { .promised }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        do {
            guard let bytes = png.promisedData() else { throw CocoaError(.fileWriteUnknown) }
            if type == .png { return bytes }
            try bytes.write(to: url, options: .atomic)
            return url.absoluteString
        } catch {
            Task { @MainActor in NSApp.presentError(error) }
            return nil
        }
    }
}

@MainActor final class PreviewDragButton: NSButton, NSDraggingSource {
    private var origin: CGPoint?
    private var file: URL?
    var isDragging: Bool { file != nil }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        origin = event.locationInWindow
        highlight(true)
    }

    override func mouseUp(with event: NSEvent) {
        origin = nil
        highlight(false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin, origin.distance(to: event.locationInWindow) >= 3, let window else { return }
        self.origin = nil
        highlight(false)
        do {
            guard let item = try prepareDrag(at: convert(event.locationInWindow, from: nil)) else { return }
            beginDraggingSession(with: [item], event: event, source: self)
        } catch {
            NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
        }
    }

    func prepareDrag(at point: CGPoint) throws -> NSDraggingItem? {
        guard !isDragging, let editor = window as? SnapshotEditor,
            let session = editor.prepareExport(), let art = session.art else { return nil }
        let png = session.previewPNG(art, reuse: editor.copied)
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("Kiri-\(UUID().uuidString)")
        try files.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent(session.pngFilename)
        file = url
        let item = NSDraggingItem(pasteboardWriter: DraggedPNG(png, url: url))
        let frame = NSRect(x: point.x - 32, y: point.y - 32, width: 64, height: 64)
        item.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(for: .png))
        return item
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .copy }

    func draggingSession(
        _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        finishDrag(operation)
    }

    func finishDrag(_ operation: NSDragOperation) {
        guard let directory = file?.deletingLastPathComponent() else { return }
        file = nil
        if operation.isEmpty {
            try? FileManager.default.removeItem(at: directory)
            return
        }
        // Apps may open an attachment asynchronously, even after the preview closes.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3600) {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
