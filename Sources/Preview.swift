import AppKit

struct PreviewCopy {
    let artwork: Artwork
    let png: PNGExport
    var outcome: Clipboard.Outcome?

    func matches(_ art: Artwork) -> Bool {
        artwork.rect == art.rect && artwork.marks == art.marks
    }
}

extension Session {
    private var settledSelection: Artwork? {
        guard !finished, editor == nil, sourceURL == nil, !loading, gesture == nil, field == nil,
            tool == .select, currentPanel?.isVisible == true else { return nil }
        return art
    }

    func prepareSettledPreview() {
        guard previewPreparation == nil, let art = settledSelection, preparedPreview?.matches(art) != true else { return }
        previewPreparation = Task { [weak self] in
            let png = self?.prepareIfIdle()
            _ = await png?.bytes
            // Coalesce intervening edits into a single export of the latest settled selection.
            self?.previewPreparation = nil
            self?.prepareSettledPreview()
        }
    }

    private func prepareIfIdle() -> PNGExport? {
        guard let art = settledSelection else { return nil }
        preparePreview(art)
        preparedEditor = snapshotEditor(on: currentPanel?.screen ?? NSScreen.main)
        return preparedPreview?.png
    }

    func preparePreview(_ art: Artwork) {
        guard editor == nil, preparedPreview?.matches(art) != true else { return }
        preparedPreview = PreviewCopy(artwork: art, png: exportPNG(art))
    }

    func previewSelection() {
        guard !finished, !App.shared.busy, let art else { return }
        if let editor {
            editor.copySelection()
        } else {
            let copy = copyPreview(art, reuse: preparedPreview)
            preparedPreview = nil
            editSnapshot(on: currentPanel?.screen ?? NSScreen.main, copy: copy)
        }
    }

    func previewPNG(_ art: Artwork, reuse: PreviewCopy?) -> PNGExport {
        if let reuse, reuse.matches(art) { return reuse.png }
        return exportPNG(art)
    }

    func copyPreview(_ art: Artwork, reuse: PreviewCopy? = nil) -> PreviewCopy {
        let png = previewPNG(art, reuse: reuse)
        Clipboard.copy(png, to: clipboard) { [weak self] outcome in
            if let editor = self?.editor, editor.copied?.png === png {
                editor.copied?.outcome = outcome
                editor.updateCopyButton()
            }
            if case .failed = outcome { NSApp.presentError(CocoaError(.fileWriteUnknown)) }
        }
        return PreviewCopy(artwork: art, png: png)
    }
}

extension SnapshotEditor {
    func prepareExport() -> Session? {
        guard let session = canvas.session, session.editor === self, !session.finished,
            session.gesture == nil, attachedSheet == nil, !writing else { return nil }
        session.commitText()
        return session
    }

    @objc func copySelection() {
        guard let session = prepareExport(), let art = session.art else { return }
        copied = session.copyPreview(art, reuse: copied)
        updateCopyButton()
    }

    @objc func saveAs() {
        guard let session = prepareExport() else { return }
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
            try await session.previewPNG(art, reuse: copied).save(to: url)
            session.finish()
        } catch {
            if !session.finished { NSAlert(error: error).beginSheetModal(for: self, completionHandler: nil) }
        }
    }
}
