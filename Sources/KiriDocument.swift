import AppKit
import CryptoKit

struct KiriDocument: Sendable {
    private struct Manifest: Codable {
        let schemaVersion: Int
        let sourceSHA256: String
        let marks: [AgentMark]
    }

    private let source: Data
    private let manifest: Data
    let marks: [AgentMark]
    var revision: String { Self.digest(manifest) }

    private static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func validateIDs(_ marks: [AgentMark]) throws {
        var seen = Set<String>()
        guard marks.count <= 512 else { throw AgentError("invalid_marks", "Use at most 512 marks.") }
        for mark in marks {
            guard let id = mark.id, id.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}/) != nil,
                seen.insert(id).inserted
            else {
                throw AgentError(
                    "invalid_marks",
                    "Use unique mark IDs of 1–64 letters, digits, dots, dashes or underscores. Start with a letter or digit."
                )
            }
        }
    }

    init(source: Data, marks: [AgentMark]) throws {
        var items = marks
        for index in items.indices where items[index].id == nil {
            items[index].id = UUID().uuidString.lowercased()
        }
        try Self.validateIDs(items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Manifest(schemaVersion: 1, sourceSHA256: Self.digest(source), marks: items))
        guard data.count <= Self.manifestLimit else {
            throw AgentError("invalid_marks", "The document's marks exceed 2 MiB.")
        }
        self.source = source
        self.manifest = data
        self.marks = items
    }

    private static let manifestLimit = 2 * 1024 * 1024
    private static let sourceLimit = 1024 * 1024 * 1024

    init(opening url: URL) throws {
        let invalid = AgentError(
            "invalid_document", "Expected a .kiri directory with valid marks.json and its matching source.png.")
        let manager = FileManager.default
        func read(_ name: String, limit: Int) throws -> Data {
            let entry = url.appendingPathComponent(name)
            guard let attributes = try? manager.attributesOfItem(atPath: entry.path),
                attributes[.type] as? FileAttributeType == .typeRegular,
                let size = attributes[.size] as? Int, size > 0, size <= limit,
                let bytes = try? Data(contentsOf: entry), bytes.count == size
            else { throw invalid }
            return bytes
        }
        guard url.pathExtension.lowercased() == "kiri",
            (try? manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
        else { throw invalid }
        let bytes = try read("marks.json", limit: Self.manifestLimit)
        guard let info = try? JSONDecoder().decode(Manifest.self, from: bytes), info.schemaVersion == 1
        else { throw invalid }
        try Self.validateIDs(info.marks)
        let image = try read("source.png", limit: Self.sourceLimit)
        guard info.sourceSHA256 == Self.digest(image) else { throw invalid }
        source = image
        manifest = bytes
        marks = info.marks
    }

    func display() throws -> Display { try AgentCLI.readPNG(source) }

    @MainActor func inspect(at url: URL) throws -> AgentCLI.Object {
        let display = try display()
        for (index, item) in marks.enumerated() {
            _ = try item.mark(in: display.rect, index: index)
        }
        return [
            "format": "kiri", "path": url.path, "schemaVersion": 1, "revision": revision,
            "width": display.image.width, "height": display.image.height,
            "marks": try JSONSerialization.jsonObject(with: JSONEncoder().encode(marks)),
        ]
    }

    @MainActor func render() async throws -> (AgentCLI.Object, Data) {
        try await AgentCLI.encode(display(), marks: marks, live: false)
    }

    @MainActor func write(to url: URL) async throws -> AgentCLI.Object {
        var (result, preview) = try await render()
        let manager = FileManager.default
        let staging = url.deletingLastPathComponent().appendingPathComponent(".kiri-\(UUID().uuidString)")
        do {
            try manager.createDirectory(
                at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? manager.removeItem(at: staging) }
            try source.write(to: staging.appendingPathComponent("source.png"), options: .withoutOverwriting)
            try manifest.write(to: staging.appendingPathComponent("marks.json"), options: .withoutOverwriting)
            try preview.write(to: staging.appendingPathComponent("preview.png"), options: .withoutOverwriting)
            // Publish only a complete document, even if another writer chose the same path.
            guard renamex_np(staging.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            if manager.fileExists(atPath: url.path) {
                throw AgentError("output_exists", "Choose a new output path.")
            }
            throw AgentError("write_failed", "Could not create \(url.path). Choose a new path in a writable directory.")
        }
        result["path"] = url.path
        result["format"] = "kiri"
        result["revision"] = revision
        result["preview"] = url.appendingPathComponent("preview.png").path
        result["editURL"] = try? EditLink.issue(for: url, revision: revision).absoluteString
        return result
    }

    enum Change {
        case add([AgentMark])
        case patch(id: String, json: Data)
        case delete(id: String)
    }

    func applying(_ change: Change, revision expected: String) throws -> Self {
        guard expected == revision else {
            throw AgentError("stale_revision", "The document changed. Run kiri inspect again before editing.")
        }
        func index(of id: String) throws -> Int {
            guard let index = marks.firstIndex(where: { $0.id == id }) else {
                throw AgentError("mark_not_found", "Run kiri inspect to find the mark ID.")
            }
            return index
        }
        var next = marks
        switch change {
        case .add(let items):
            guard !items.isEmpty else { throw AgentError("invalid_marks", "Add at least one mark.") }
            next += items
        case .delete(let id):
            next.remove(at: try index(of: id))
        case .patch(let id, let json):
            let i = try index(of: id)
            next[i] = try marks[i].patch(json)
        }
        return try Self(source: source, marks: next)
    }
}

extension AgentMark {
    fileprivate func patch(_ data: Data) throws -> Self {
        let invalid = AgentError(
            "invalid_marks",
            "Patch a \(type) with a nonempty JSON object. Keep id and type unchanged. See kiri help marks \(type).")
        var fields: Set<String> = ["color", "width"]
        switch type {
        case "rect": fields.insert("rect")
        case "redact": fields = ["rect"]
        case "mosaic": fields = points == nil ? ["rect", "blockSize"] : ["points", "width", "blockSize"]
        case "pen": fields.insert("points")
        case "text": fields.formUnion(["at", "text", "size", "border"])
        case "arrow", "line":
            fields.formUnion(["from", "to", "text", "style", "pattern", "arrowheads", "size", "background"])
        default: throw invalid
        }
        guard data.count <= 1_048_576, let change = try? JSONSerialization.jsonObject(with: data) as? AgentCLI.Object,
            !change.isEmpty, fields.isSuperset(of: change.keys),
            var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? AgentCLI.Object
        else { throw invalid }
        object.merge(change) { _, new in new }
        guard let item = try? JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: object))
        else { throw invalid }
        return item
    }
}
