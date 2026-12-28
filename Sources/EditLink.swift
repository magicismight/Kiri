import Foundation

struct EditLink: Sendable {
    private struct Reference: Codable {
        let path: String
        let revision: String
    }

    private let id: UUID
    private var url: URL { URL(string: "kiri://edit/\(id.uuidString.lowercased())")! }
    private var record: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Kiri-Edit-\(id.uuidString).json")
    }

    private init(id: UUID) { self.id = id }

    init?(_ url: URL) {
        guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
        self.init(id: id)
        guard url.absoluteString == self.url.absoluteString else { return nil }
    }

    // Only the local writer chooses a path. A URL from a browser cannot supply one.
    static func issue(for file: URL, revision: String) throws -> URL {
        let link = EditLink(id: UUID())
        let reference = Reference(path: file.path, revision: revision)
        try JSONEncoder().encode(reference).write(to: link.record, options: .withoutOverwriting)
        return link.url
    }

    func load() throws -> (file: URL, display: Display, marks: [AgentMark]) {
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: record))
        let file = URL(fileURLWithPath: reference.path)
        let document = try KiriDocument(opening: file)
        guard document.revision == reference.revision else { throw CocoaError(.fileReadCorruptFile) }
        return (file, try document.display(), document.marks)
    }
}
