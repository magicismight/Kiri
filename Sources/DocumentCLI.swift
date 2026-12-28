import Foundation

extension AgentCLI {
    enum OutputFormat: String {
        case png, kiri

        func destination(_ output: URL?) throws -> URL {
            let url =
                output
                ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("Kiri-\(UUID().uuidString).\(rawValue)")
            guard url.pathExtension.lowercased() == rawValue else {
                throw AgentError("invalid_output", "Use a .\(rawValue) output path for this format.")
            }
            guard !FileManager.default.fileExists(atPath: url.path) else {
                throw AgentError("output_exists", "Choose a new output path.")
            }
            return url
        }
    }

    static func documentCommand(_ action: String, _ arguments: ArraySlice<String>) async throws -> Object {
        var args = arguments
        let usage = AgentError("invalid_arguments", "Run kiri \(action) --help for usage.")
        guard let name = args.popFirst(), !name.isEmpty, !name.hasPrefix("-") else { throw usage }
        let input = file(name)
        if action == "inspect" {
            guard args.isEmpty else { throw usage }
            return try KiriDocument(opening: input).inspect(at: input)
        }

        var output: URL?
        var options: [String: String] = [:]
        while let flag = args.popFirst() {
            switch flag {
            case "--output", "-o":
                guard output == nil, let path = args.popFirst(), !path.isEmpty else { throw usage }
                output = file(path)
            case "--rev", "--id", "--patch", "--add":
                guard action == "edit", options[flag] == nil, let value = args.popFirst(), !value.isEmpty else {
                    throw usage
                }
                options[flag] = value
            case "--delete":
                guard action == "edit", options[flag] == nil else { throw usage }
                options[flag] = ""
            default: throw usage
            }
        }
        if let output, output.resolvingSymlinksInPath().path.hasPrefix(input.resolvingSymlinksInPath().path + "/") {
            throw AgentError("invalid_output", "Choose a destination outside the input document.")
        }
        if action == "export" {
            let url = try OutputFormat.png.destination(output)
            let document = try KiriDocument(opening: input)
            let (info, png) = try await document.render()
            try writePNG(png, to: url)
            return info.merging([
                "input": input.path, "path": url.path, "format": "png", "inputRevision": document.revision,
            ]) { _, new in new }
        }

        guard let output, let revision = options["--rev"] else { throw usage }
        let url = try OutputFormat.kiri.destination(output)
        let change: KiriDocument.Change
        switch (options["--id"], options["--patch"], options["--delete"], options["--add"]) {
        case (let id?, let patch?, nil, nil): change = .patch(id: id, json: try jsonArgument(patch))
        case (let id?, nil, .some, nil): change = .delete(id: id)
        case (nil, nil, nil, let value?): change = .add(try AgentMark.parse(jsonArgument(value)))
        default: throw usage
        }
        let document = try KiriDocument(opening: input).applying(change, revision: revision)
        var result = try await document.write(to: url)
        result["input"] = input.path
        result["inputRevision"] = revision
        return result
    }
}
