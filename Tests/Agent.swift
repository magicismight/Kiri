import AppKit

extension Smoke {
    static func runCLI(_ cli: URL, _ args: [String], exit: Int32 = 0) throws -> [String: Any] {
        let process = Process()
        process.executableURL = cli
        process.arguments = args
        let pipe = Pipe()
        if exit == 0 { process.standardOutput = pipe } else { process.standardError = pipe }
        try process.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let body = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        precondition(
            process.terminationStatus == exit && body["ok"] as? Bool == (exit == 0),
            "\(args.first ?? "") \(body)")
        return body
    }

    // Opt-in end-to-end check against the installed app. Only capture our synthetic window.
    @MainActor static func exerciseAgent() async throws {
        let missing = "io.github.magicismight.Kiri.test.\(UUID().uuidString)"
        do {
            _ = try await AgentBridge.send(.status, serviceName: missing)
            preconditionFailure("An absent XPC service returned success")
        } catch let error as AgentError {
            precondition(error.code == "service_unavailable" && error.exitCode == 1)
            print("Passed unreachable service handling")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let cli = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/kiri")
        func run(_ args: [String], exit: Int32 = 0) throws -> [String: Any] {
            try runCLI(cli, args, exit: exit)
        }
        let status = try run(["status"])
        guard status["screenCapture"] as? Bool == true && status["agentEnabled"] as? Bool == true else {
            throw AgentError("unavailable", "This test requires active screen access and agent capture.")
        }
        let board = NSPasteboard.general.changeCount
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 220), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.title = "Kiri test surface"
        window.backgroundColor = .white
        let sample = NSTextField(labelWithString: "Kiri test window")
        sample.frame = NSRect(x: 28, y: 80, width: 320, height: 42)
        sample.font = .systemFont(ofSize: 24, weight: .medium)
        sample.textColor = .black
        window.contentView?.addSubview(sample)
        window.center()
        window.orderFrontRegardless()
        window.display()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(120))
        let file = dir.appendingPathComponent("capture.png")
        let annotated = dir.appendingPathComponent("annotated.png")
        let marks =
            ##"[{"type":"rect","rect":[18,80,255,60],"color":"#FF453A"},{"type":"arrow","from":[364,182],"to":[265,130],"text":"Title","background":"white","arrowheads":"both","pattern":"dotted"},{"type":"text","at":[22,28],"text":"Review"},{"type":"line","from":[20,166],"to":[210,166],"style":"curve","pattern":"dashed"},{"type":"pen","points":[[5,5],[9,9]]},{"type":"redact","rect":[28,90,84,40]},{"type":"mosaic","rect":[116,90,96,40],"blockSize":8}]"##
        let target = ["capture", "--window", String(window.windowNumber)]
        let listed = try run(["windows", "--app", "smoke"])["windows"] as! [[String: Any]]
        let ownFrame = listed.first { ($0["id"] as? Int) == window.windowNumber }?["frame"] as? [Double]
        let capture = try run(target + ["-o", file.path])
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        precondition(capture["format"] as? String == "png" && files == [file.lastPathComponent])
        print("Window", capture["width"]!, capture["height"]!, capture["scale"]!)
        precondition(ownFrame?.count == 4)
        guard capture["width"] as? Int == 400 && capture["height"] as? Int == 220 else {
            throw AgentError("wrong_size", "Unexpected window dimensions.")
        }
        let original = try Data(contentsOf: file)
        let result = try run(["annotate", file.path, "--marks", marks, "-o", annotated.path])
        let updated = try Data(contentsOf: annotated)
        let preserved = try Data(contentsOf: file)
        precondition(original == preserved && updated != original && result["marks"] as? Int == 7)
        let document = dir.appendingPathComponent("capture.kiri")
        let receipt = try run(target + ["--format", "kiri", "--marks", marks, "-o", document.path])
        precondition(receipt["marks"] as? Int == 7 && receipt["scale"] as? Int == 1 && receipt["origin"] != nil)
        let reopened = try run(["inspect", document.path])
        let items = reopened["marks"] as! [[String: Any]]
        precondition(items.count == 7 && items.allSatisfy { $0["id"] != nil })
        let clean = try Data(contentsOf: document.appendingPathComponent("source.png"))
        let preview = try Data(contentsOf: document.appendingPathComponent("preview.png"))
        precondition(clean == original && preview != clean)
        print("Passed editable window capture with a clean source and seven marks")
        let native = try run(
            target + ["--native", "--marks", marks, "-o", dir.appendingPathComponent("native.png").path])
        let scale = Int(window.backingScaleFactor)
        print("Native window", native["width"]!, native["height"]!, native["scale"]!)
        precondition(
            native["width"] as? Int == 400 * scale && native["height"] as? Int == 220 * scale, "\(native)")
        _ = try run(["annotate", file.path, "--marks", marks, "-o", file.path], exit: 5)
        _ = try run(
            ["capture", "--window", "4294967295", "-o", dir.appendingPathComponent("missing.png").path], exit: 4)
        _ = try run(["capture", "--front", "--all"], exit: 2)
        _ = try run(
            ["annotate", file.path, "--marks", #"[{"type":"text","at":[500,5],"text":"Offscreen"}]"#], exit: 2)
        precondition(board == NSPasteboard.general.changeCount)
        print(
            "Passed agent window capture, native scale, seven mark types, no overwrite, errors and unchanged clipboard"
        )
    }
}
