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
        let ready = png.readyData
        let registered = ready.map { item.setData($0, forType: .png) }
            ?? item.setDataProvider(PNGProvider(png), forTypes: [.png])
        if registered { board.clearContents() }
        let published = registered && board.writeObjects([item])
        let generation = board.changeCount
        writes[name] = Task {
            if published, ready == nil { _ = await png.bytes }
            guard !Task.isCancelled else { return }
            writes[name] = nil
            guard board.changeCount == generation else { return completion(.superseded) }
            // Resolve the same provider as an immediate paste so the item survives app exit.
            guard published, ready != nil || item.data(forType: .png) != nil else { return completion(.failed) }
            completion(.copied(generation))
        }
    }
}
