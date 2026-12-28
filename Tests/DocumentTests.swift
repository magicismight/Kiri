import Foundation

extension Smoke {
    // Use a fresh process per command. Only the document survives between edits.
    static func exerciseDocuments() throws {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: dir) }
        func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
        func run(_ args: [String], exit: Int32 = 0) throws -> [String: Any] {
            try runCLI(Bundle.main.executableURL!, ["--cli"] + args, exit: exit)
        }
        func reject(_ args: [String], _ kind: String) throws {
            let reply = try run(args, exit: AgentError.codes[kind]!)
            let error = reply["error"] as! [String: Any]
            precondition(error["kind"] as? String == kind, "\(args) \(error)")
        }

        let source = file("original.png")
        try manager.copyItem(at: URL(fileURLWithPath: "docs/frame.png"), to: source)
        let original = try Data(contentsOf: source)
        let marks =
            #"[{"type":"arrow","id":"save","from":[90,130],"to":[240,260]},{"type":"rect","rect":[20,20,120,80]}]"#
        let annotate = ["annotate", source.path, "--marks", marks]
        let flat = try run(annotate + ["-o", file("one-off.png").path])
        let entries = try manager.contentsOfDirectory(atPath: dir.path)
        precondition(flat["format"] as? String == "png" && flat["revision"] == nil && entries.count == 2)
        precondition(flat["editURL"] == nil)
        let first = file("first.kiri")
        try reject(annotate + ["--format", "png", "-o", first.path], "invalid_output")
        try reject(["capture", "--format", "kiri", "-o", file("bad.png").path], "invalid_output")
        try reject(["capture", "--format", "other"], "invalid_arguments")
        try reject(annotate + ["--format", "kiri", "--format", "png"], "invalid_arguments")
        let temporary = try run(annotate + ["--format", "kiri"])
        let temporaryDoc = URL(fileURLWithPath: temporary["path"] as! String)
        let temporaryLink = URL(string: temporary["editURL"] as! String)!
        let review = try EditLink(temporaryLink)!.load()
        precondition(review.file.path == temporaryDoc.path && review.marks.count == 2)
        precondition(temporaryLink.scheme == "kiri" && temporaryLink.host == "edit")
        precondition(UUID(uuidString: temporaryLink.lastPathComponent) != nil)
        for invalid in [
            "kiri://edit?path=/tmp/some.kiri", "kiri://edit/../../test", "kiri://capture/\(temporaryLink.lastPathComponent)",
            "file:///\(temporaryLink.lastPathComponent)", temporaryLink.absoluteString + "?action=copy",
            temporaryLink.absoluteString + "#other", "kiri://edit/a/\(temporaryLink.lastPathComponent)",
        ] {
            precondition(EditLink(URL(string: invalid)!) == nil)
        }
        precondition(temporaryDoc.pathExtension == "kiri" && temporaryDoc.lastPathComponent.hasPrefix("Kiri-"))
        precondition(temporaryDoc.deletingLastPathComponent().path == manager.temporaryDirectory.path)
        defer { try? manager.removeItem(at: temporaryDoc) }
        let receipt = try run(annotate + ["-o", first.path])
        let flatPNG = try Data(contentsOf: file("one-off.png"))
        let preview = try Data(contentsOf: URL(fileURLWithPath: receipt["preview"] as! String))
        let unchanged = try Data(contentsOf: source)
        precondition(receipt["format"] as? String == "kiri" && receipt["marks"] as? Int == 2)
        precondition(original == unchanged && preview == flatPNG && flatPNG != original)
        let info = try manager.attributesOfItem(atPath: first.path)
        precondition(info[.posixPermissions] as? Int == 0o700)
        try reject(annotate + ["--format", "kiri", "-o", first.path], "output_exists")

        let input = file("next session.kiri")
        try manager.moveItem(at: first, to: input)
        let priorLink = EditLink(URL(string: receipt["editURL"] as! String)!)!
        precondition((try? priorLink.load()) == nil)
        try manager.removeItem(at: source)
        let inspected = try run(["inspect", input.path, "--json"])
        let revision = inspected["revision"] as! String
        let items = inspected["marks"] as! [[String: Any]]
        precondition(revision == receipt["revision"] as? String && items[0]["id"] as? String == "save")
        let boxID = items[1]["id"] as! String
        let output = file("v2.kiri")
        let edit = ["edit", input.path, "--rev", revision, "-o", output.path]
        try reject(["export", input.path, "-o", input.appendingPathComponent("bad.png").path], "invalid_output")
        let patch = edit + ["--id", "save", "--patch"]
        try reject(patch + [#"{"type":"pen"}"#], "invalid_marks")
        try reject(patch + [#"{"id":"another"}"#], "invalid_marks")
        try reject(patch + [#"{"too":[20,30]}"#], "invalid_marks")
        try reject(patch + [#"{"to":[99999,10]}"#], "invalid_marks")
        try reject(edit + ["--id", "missing", "--delete"], "mark_not_found")
        try reject(edit + ["--add", marks], "invalid_marks")
        try reject(edit + ["--id", "save", "--delete", "--add", marks], "invalid_arguments")
        precondition(!manager.fileExists(atPath: output.path))
        try manager.removeItem(at: input.appendingPathComponent("preview.png"))
        let edited = try run(patch + [#"{"to":[420,300]}"#])
        let newLink = EditLink(URL(string: edited["editURL"] as! String)!)!
        let opened = try newLink.load()
        precondition(opened.marks[0].to == [420, 300])
        try manager.copyItem(at: output, to: first)
        precondition((try? priorLink.load()) == nil)
        let second = try run(["inspect", output.path])
        let next = second["revision"] as! String
        let updated = second["marks"] as! [[String: Any]]
        precondition(edited["inputRevision"] as? String == revision && next != revision)
        precondition(updated[0]["to"] as? [Int] == [420, 300] && updated[0]["id"] as? String == "save")
        precondition(NSDictionary(dictionary: items[1]).isEqual(to: updated[1]))
        let prior = try run(["inspect", input.path])
        precondition(NSDictionary(dictionary: inspected).isEqual(to: prior))
        let clean = try Data(contentsOf: input.appendingPathComponent("source.png"))
        let cleanCopy = try Data(contentsOf: output.appendingPathComponent("source.png"))
        precondition(clean == cleanCopy)
        let share = file("share.png")
        let export = ["export", output.path, "-o", share.path]
        _ = try run(export)
        try reject(export, "output_exists")
        let png = try Data(contentsOf: share)
        let rendered = try Data(contentsOf: output.appendingPathComponent("preview.png"))
        precondition(png == rendered && png != preview)

        let v3 = file("v3.kiri")
        let delete = ["edit", output.path, "--id", "save", "--delete", "-o", v3.path, "--rev"]
        try reject(delete + [revision], "stale_revision")
        let v3Info = try run(delete + [next])
        let v4 = file("v4.kiri")
        let v4Info = try run([
            "edit", v3.path, "--id", boxID, "--rev", v3Info["revision"] as! String, "--delete", "-o", v4.path,
        ])
        let restored = try Data(contentsOf: v4.appendingPathComponent("preview.png"))
        precondition(restored == clean && v4Info["marks"] as? Int == 0)
        let v5 = try run([
            "edit", v4.path, "--rev", v4Info["revision"] as! String, "--add", marks, "-o", file("v5.kiri").path,
        ])
        precondition(v5["marks"] as? Int == 2)
        let masks = #"""
            [{"type":"redact","id":"secret","rect":[4,8,90,24]},
             {"type":"mosaic","id":"face","rect":[80,20,54,54]},
             {"type":"mosaic","id":"stroke","points":[[20,50],[90,70]],"width":20}]
            """#
        let privateDoc = file("private.kiri")
        let masked = try run([
            "edit", v4.path, "--rev", v4Info["revision"] as! String, "--add", masks, "-o", privateDoc.path,
        ])
        let resized = file("resized.kiri")
        let update = ["edit", privateDoc.path, "--rev", masked["revision"] as! String, "-o", resized.path, "--id"]
        try reject(update + ["secret", "--patch", #"{"blockSize":12}"#], "invalid_marks")
        try reject(update + ["secret", "--patch", #"{"rect":[10,10,0,5]}"#], "invalid_marks")
        try reject(update + ["face", "--patch", #"{"blockSize":1}"#], "invalid_marks")
        try reject(update + ["stroke", "--patch", #"{"points":[]}"#], "invalid_marks")
        try reject(update + ["stroke", "--patch", #"{"rect":[2,2,50,40]}"#], "invalid_marks")
        _ = try run(update + ["face", "--patch", #"{"blockSize":24}"#])
        let patched = try run(["inspect", resized.path])["marks"] as! [[String: Any]]
        precondition(patched[0]["type"] as? String == "redact" && patched[1]["blockSize"] as? Int == 24)
        precondition(patched[2]["points"] as? [[Int]] == [[20,50],[90,70]] && patched[2]["width"] as? Int == 20)
        let flatMask = file("redacted.png")
        _ = try run(["export", resized.path, "-o", flatMask.path])
        let maskBytes = try Data(contentsOf: flatMask)
        let maskPreview = try Data(contentsOf: resized.appendingPathComponent("preview.png"))
        let maskSource = try Data(contentsOf: resized.appendingPathComponent("source.png"))
        precondition(maskBytes == maskPreview && maskBytes != clean && maskSource == clean)
        try flatPNG.write(to: input.appendingPathComponent("source.png"))
        try reject(["inspect", input.path], "invalid_document")
        try Data("{}".utf8).write(to: output.appendingPathComponent("marks.json"))
        try reject(["export", output.path], "invalid_document")
        print("Passed PNG defaults, portable .kiri documents, mark IDs, patch/add/delete, export and failure handling")
    }
}
