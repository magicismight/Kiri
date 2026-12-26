import AppKit
import ImageIO
import UniformTypeIdentifiers

enum PNG {
    // Image I/O owns only the immutable rendered pixels. No views cross threads.
    static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { return nil }
        return data as Data
    }

    static func write(_ image: CGImage, to url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            guard let data = encode(image) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
        }.value
    }
}

// Publish the item immediately. A paste waits only for this item's bytes. If the
// user copies something else first, no later task can replace the new clipboard.
final class CopiedPNG: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Kiri.PNG", qos: .userInitiated)
    private var data: Data?  // Accessed only on queue.

    init(_ image: CGImage) {
        super.init()
        queue.async { self.data = PNG.encode(image) }
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType
    ) {
        if let bytes = queue.sync(execute: { data }) {
            item.setData(bytes, forType: type)
        }
    }

    @MainActor @discardableResult
    static func write(_ image: CGImage, to board: NSPasteboard) throws -> CopiedPNG {
        let copy = CopiedPNG(image)
        try copy.publish(to: board)
        return copy
    }

    @MainActor func publish(to board: NSPasteboard) throws {
        let item = NSPasteboardItem()
        guard item.setDataProvider(self, forTypes: [.png]) else { throw CocoaError(.fileWriteUnknown) }
        board.clearContents()
        guard board.writeObjects([item]) else { throw CocoaError(.fileWriteUnknown) }
    }

    // The preview owns the same export even if another application replaces the pasteboard.
    func save(to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    guard let data = self.data else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: url, options: .atomic)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
