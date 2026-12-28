import AppKit
import ImageIO
import UniformTypeIdentifiers

enum PNG {
    static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { return nil }
        return data as Data
    }

    static func write(_ image: CGImage, to url: URL) async throws {
        try await PNGExport { image }.save(to: url)
    }
}

final class PNGExport: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Kiri.PNG", qos: .userInitiated)
    private var data: Data?  // Accessed only on queue.

    init(render: @escaping @Sendable () -> CGImage?) {
        queue.async {
            self.data = autoreleasepool { render().flatMap(PNG.encode) }
        }
    }

    var bytes: Data? {
        get async {
            await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: self.data) }
            }
        }
    }

    // AppKit requires the promised bytes before a paste or drag callback returns.
    func promisedData() -> Data? { queue.sync { data } }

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
