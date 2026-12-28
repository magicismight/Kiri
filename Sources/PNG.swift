import AppKit
import ImageIO
import Synchronization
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

final class PNGExport: Sendable {
    private let queue = DispatchQueue(label: "Kiri.PNG", qos: .userInitiated)
    private let result = Mutex<Data?>(nil)
    var readyData: Data? { result.withLock { $0 } }

    init(render: @escaping @Sendable () -> CGImage?) {
        queue.async {
            let data = autoreleasepool { render().flatMap(PNG.encode) }
            self.result.withLock { $0 = data }
        }
    }

    var bytes: Data? {
        get async {
            if let readyData { return readyData }
            return await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: self.readyData) }
            }
        }
    }

    // AppKit requires the promised bytes before a paste or drag callback returns.
    func promisedData() -> Data? { readyData ?? queue.sync { readyData } }

    func save(to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    guard let data = self.readyData else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: url, options: .atomic)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
