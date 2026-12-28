import AppKit

extension Smoke {
    // Use a disposable preference domain and a fake hotkey registry. Never take
    // the user's shortcut, change their capture permission or talk to the live app.
    @MainActor static func exerciseConfiguration() throws {
        typealias Object = AgentCLI.Object
        let suite = "io.github.magicismight.Kiri.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var registered: Shortcut? = .standard
        var occupied: Shortcut?
        var screenAccess = false
        func makeConfiguration() -> Configuration {
            Configuration(
                defaults: defaults,
                register: { key in
                    guard key != occupied else { return false }
                    registered = key
                    return true
                },
                activeShortcut: { registered }, screenAccess: { screenAccess })
        }
        var config = makeConfiguration()
        @discardableResult
        func run(_ command: String) throws -> Object {
            let args = command.split(separator: " ").map(String.init)
            let request = AgentRequest.config(try ConfigRequest.parse(args[...]))
            let data = try JSONEncoder().encode(request)
            guard case .config(let decoded) = try JSONDecoder().decode(AgentRequest.self, from: data)
            else { preconditionFailure("Lost configuration request") }
            let result = try config.respond(to: decoded)
            precondition(JSONSerialization.isValidJSONObject(result))
            return result
        }
        func reject(_ command: String, _ code: String) throws {
            let before = defaults.persistentDomain(forName: suite) ?? [:]
            let active = registered
            do {
                try run(command)
                preconditionFailure("Unexpected success for \(command)")
            } catch let error as AgentError {
                precondition(error.code == code, "\(command) returned \(error)")
                if code == "approval_required" {
                    precondition(error.humanAction?["kind"] as? String == "app_access")
                }
            }
            precondition(NSDictionary(dictionary: before).isEqual(to: defaults.persistentDomain(forName: suite) ?? [:]))
            precondition(registered == active)
        }

        func checkAccess(_ expected: String?, key: String?) throws {
            let status = config.captureAccess.status
            let setting = try run("get agentEnabled")["setting"] as! Object
            precondition(status["agentCaptureReady"] as? Bool == (expected == nil))
            precondition(setting["effective"] as? Bool == (expected == nil))
            for result in [status, setting] {
                let action = result["humanAction"] as? Object
                precondition(action?["kind"] as? String == expected && action?["key"] as? String == key)
            }
            if let error = config.captureAccess.blocker {
                let response = try JSONSerialization.jsonObject(with: error.data) as! Object
                let body = response["error"] as! Object
                precondition((body["humanAction"] as? Object)?["kind"] as? String == expected)
            }
        }

        let initial = try run("list")["settings"] as! [Object]
        precondition(initial.count == 2 && initial[0]["saved"] is NSNull && initial[0]["effective"] as? String == "⌃⌘A")
        precondition(initial[0]["kind"] as? String == "preference" && initial[0]["humanAction"] == nil)
        precondition(initial[1]["kind"] as? String == "app_access")
        precondition(initial[1]["value"] as? Bool == true && initial[1]["effective"] as? Bool == false)
        precondition(initial[1]["pending"] != nil)
        try checkAccess("system_permission", key: "screenCapture")
        for action in ["set screenCapture true", "reset screenCapture", "undo screenCapture"] {
            try reject("\(action) --rev 0", "invalid_arguments")
        }
        screenAccess = true
        try checkAccess(nil, key: nil)
        let access = try run("get agentEnabled")["setting"] as! Object
        precondition(access["effective"] as? Bool == true && access["pending"] == nil)
        for invalid in [
            "get unknown", "list extra", "set shortcut ctrl+b", "set shortcut cmd --rev 0",
            "set shortcut shift+q --rev 0", "set shortcut ctrl++a --rev 0", "set shortcut ctrl+control+a --rev 0",
            "set shortcut ctrl+F1 --rev 0", "set agentEnabled 1 --rev 0", "set agentEnabled false --rev -1",
            "undo shortcut --rev 0 extra", "reset shortcut",
        ] {
            try reject(invalid, "invalid_arguments")
        }
        try reject("undo shortcut --rev 0", "nothing_to_undo")
        // Revocation blocks live captures, but leaves ordinary preferences editable.
        screenAccess = false
        let first = try run("set shortcut cmd+option+shift+7 --rev 0")
        try checkAccess("system_permission", key: "screenCapture")
        precondition(first["changed"] as? Bool == true && first["inputRevision"] as? Int == 0)
        let info = first["setting"] as! Object
        precondition(info["revision"] as? Int == 1 && info["effective"] as? String == "⌥⇧⌘7")
        let repeatEdit = try run("set shortcut ⌥⇧⌘7 --rev 1")
        precondition(repeatEdit["changed"] as? Bool == false)
        try reject("set shortcut ctrl+k --rev 0", "stale_revision")
        try run("set agentEnabled false --rev 0")
        try checkAccess("app_access", key: "agentEnabled")
        screenAccess = true
        try checkAccess("app_access", key: "agentEnabled")
        for action in ["set agentEnabled true", "reset agentEnabled", "undo agentEnabled"] {
            try reject("\(action) --rev 1", "approval_required")
        }
        // A conflict on undo preserves both the custom shortcut and its undo record.
        config = makeConfiguration()
        occupied = .standard
        try reject("undo shortcut --rev 1", "shortcut_unavailable")
        try reject("reset shortcut --rev 1", "shortcut_unavailable")
        occupied = nil
        try run("undo shortcut --rev 1")
        precondition(registered == .standard && defaults.data(forKey: "shortcut") == nil)
        precondition(!config.agentEnabled)
        try reject("undo shortcut --rev 2", "nothing_to_undo")

        // A person can restore access from the panel, including the inherited choice.
        let panel = ShortcutPanel(configuration: config)
        func options(_ key: Setting) -> NSMenu {
            let button =
                panel.contentView!.subviews.first {
                    $0.accessibilityIdentifier() == "kiri.\(key.rawValue).options"
                } as! NSPopUpButton
            return button.menu!
        }
        let menu = options(.agentEnabled)
        precondition(menu.item(at: 1)!.title.contains("On"))
        let note = panel.contentView!.subviews.first { $0.accessibilityIdentifier() == "kiri.permission.note" }!
        precondition(note.isHidden)
        screenAccess = false
        menu.performActionForItem(at: 1)
        precondition(config.agentEnabled && defaults.object(forKey: "agentCaptureDisabled") == nil)
        try checkAccess("system_permission", key: "screenCapture")
        precondition(!note.isHidden)
        screenAccess = true
        panel.refresh(.agentEnabled)
        precondition(note.isHidden)
        try checkAccess(nil, key: nil)
        try reject("set agentEnabled false --rev 1", "stale_revision")
        try run("set shortcut ctrl+cmd+b --rev 2")
        try run("set shortcut ctrl+cmd+c --rev 3")
        try run("undo shortcut --rev 4")
        precondition(registered?.name == "⌃⌘B")
        panel.refresh(.shortcut)
        precondition(panel.record.title == "⌃⌘B")
        occupied = .standard
        options(.shortcut).performActionForItem(at: 2)
        precondition(!panel.retry.isHidden && registered?.name == "⌃⌘B")
        occupied = nil
        panel.tryAgain()
        precondition(panel.record.title == "⌃⌘A" && config.state(.shortcut).saved == nil)
        try run("undo shortcut --rev 6")
        precondition(registered?.name == "⌃⌘B")

        // An explicit default and a reset have equal values but distinct origins.
        try run("set shortcut ctrl+cmd+a --rev 7")
        try run("reset shortcut --rev 8")
        precondition(config.state(.shortcut).saved == nil)
        try run("undo shortcut --rev 9")
        precondition(config.state(.shortcut).saved == .shortcut(.standard))
        registered = nil
        let pending = try run("get shortcut")["setting"] as! Object
        precondition(pending["effective"] is NSNull && pending["pending"] != nil)
        defaults.set(true, forKey: "agentCaptureDisabled")
        precondition(!config.agentEnabled && !config.state(.agentEnabled).canUndo)
        try reject("set agentEnabled true --rev 3", "approval_required")
        print("Passed configuration discovery, scoped changes, conflict handling, access checks, undo and reset")
    }
}
