import AppKit

// Cache the exact PNG copied by the user. Changing the selection or the view
// scale has no effect on the saved pixels.
struct PreviewCopy {
    let artwork: Artwork
    let png: CopiedPNG
    let changeCount: Int

    func matches(_ art: Artwork) -> Bool {
        artwork.rect == art.rect && artwork.marks == art.marks
    }
}

extension Session {
    func previewSelection() {
        guard !finished, !App.shared.busy, let art else { return }
        if let editor {
            editor.copySelection()
            return
        }
        do {
            let copy = try copyPreview(art)
            editSnapshot(on: currentPanel?.screen ?? NSScreen.main, copy: copy)
        } catch {
            restoreEditor(error: error)
        }
    }

    func copyPreview(_ art: Artwork, reuse: PreviewCopy? = nil) throws -> PreviewCopy {
        let png: CopiedPNG
        if let reuse, reuse.matches(art) {
            png = reuse.png
        } else {
            guard let image = art.render(screens, window: single) else { throw CocoaError(.fileWriteUnknown) }
            png = CopiedPNG(image)
        }
        try png.publish(to: clipboard)
        return PreviewCopy(artwork: art, png: png, changeCount: clipboard.changeCount)
    }
}

extension SnapshotEditor {
    @objc func copySelection() {
        guard let session = canvas.session, session.gesture == nil, attachedSheet == nil, !writing else {
            return
        }
        session.commitText()
        guard let art = session.art else { return }
        do {
            copied = try session.copyPreview(art, reuse: copied)
            updateCopyButton()
        } catch {
            NSAlert(error: error).beginSheetModal(for: self, completionHandler: nil)
        }
    }

    @objc func saveAs() {
        guard let session = canvas.session, session.gesture == nil, attachedSheet == nil, !writing else {
            return
        }
        session.commitText()
        let dialog = session.savePanel()
        dialog.beginSheetModal(for: self) { [weak self] result in
            guard result == .OK, let self, let url = dialog.url else { return }
            Task { await self.save(to: url) }
        }
    }

    func save(to url: URL) async {
        guard !writing, let session = canvas.session, session.editor === self, let art = session.art else {
            return
        }
        writing = true
        App.shared.busy = true
        defer {
            writing = false
            App.shared.busy = false
        }
        do {
            if let copied, copied.matches(art) {
                try await copied.png.save(to: url)
            } else if let image = art.render(session.screens, window: session.single) {
                try await PNG.write(image, to: url)
            } else {
                throw CocoaError(.fileWriteUnknown)
            }
            session.finish()
        } catch {
            if !session.finished { NSAlert(error: error).beginSheetModal(for: self, completionHandler: nil) }
        }
    }
}
