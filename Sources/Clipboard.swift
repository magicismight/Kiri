import AppKit

private final class PNGProvider: NSObject, NSPasteboardItemDataProvider {
    let png: PNGExport

    init(_ png: PNGExport) { self.png = png }

    func pasteboard(
        _ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType
    ) {
        if let data = png.promisedData() { item.setData(data, forType: type) }
    }
}

@MainActor enum Clipboard {
    enum Outcome {
        case copied(Int)
        case superseded
        case failed
    }

    private static var writes: [NSPasteboard.Name: Task<Void, Never>] = [:]

    static func pendingWrite(to board: NSPasteboard) -> Task<Void, Never>? { writes[board.name] }

    static func copy(_ png: PNGExport, to board: NSPasteboard, completion: @escaping (Outcome) -> Void) {
        let name = board.name
        writes[name]?.cancel()
        // An immediate paste must request this PNG, even while it is still encoding.
        let item = NSPasteboardItem()
        let registered = item.setDataProvider(PNGProvider(png), forTypes: [.png])
        if registered { board.clearContents() }
        let published = registered && board.writeObjects([item])
        let generation = board.changeCount
        writes[name] = Task {
            let data = published ? await png.bytes : nil
            guard !Task.isCancelled else { return }
            writes[name] = nil
            guard board.changeCount == generation else { return completion(.superseded) }
            // Fulfill only this item so it survives process exit without republishing it.
            guard let data, item.setData(data, forType: .png) else { return completion(.failed) }
            completion(.copied(generation))
        }
    }
}
