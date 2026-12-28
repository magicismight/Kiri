import Foundation

enum Setting: String, Codable, CaseIterable {
    case shortcut, agentEnabled

    var fallback: SettingValue {
        switch self {
        case .shortcut: .shortcut(.standard)
        case .agentEnabled: .agentEnabled(true)
        }
    }

    var specification: AgentCLI.Object {
        var info: AgentCLI.Object = [
            "key": rawValue, "scope": "Current macOS user on this Mac", "default": fallback.json,
            "applies": "Immediately, without restarting Kiri.",
        ]
        switch self {
        case .shortcut:
            info["kind"] = "preference"
            info["purpose"] = "Global capture shortcut."
            info["allowed"] =
                "Ctrl, Option or Cmd, optionally Shift, plus an ANSI letter or digit. Use ctrl+cmd+a or ⌃⌘A."
            info["requires"] = "An available key combination. A conflict leaves the old shortcut active."
        case .agentEnabled:
            info["kind"] = "app_access"
            info["purpose"] = "Allow local tools to list windows and take screenshots."
            info["allowed"] = [false, true]
            info["requires"] = "Only a person can restore agent access. Live capture also needs screenCapture."
        }
        return info
    }

    func parse(_ text: String) throws -> SettingValue {
        switch self {
        case .shortcut:
            if let key = Shortcut.parse(text) { return .shortcut(key) }
            throw AgentError("invalid_arguments", "Use a shortcut such as ctrl+cmd+a with a letter or digit.")
        case .agentEnabled:
            if let value = Bool(text) { return .agentEnabled(value) }
            throw AgentError("invalid_arguments", "Use true or false for agentEnabled.")
        }
    }
}

enum SettingValue: Codable, Equatable {
    case shortcut(Shortcut)
    case agentEnabled(Bool)

    var json: Any {
        switch self {
        case .shortcut(let key): key.name
        case .agentEnabled(let enabled): enabled
        }
    }

    var label: String {
        switch self {
        case .shortcut(let key): key.name
        case .agentEnabled(let enabled): enabled ? "On" : "Off"
        }
    }
}

enum SettingEdit: Codable {
    case set(SettingValue)
    case reset, undo

    var name: String {
        switch self {
        case .set: "set"
        case .reset: "reset"
        case .undo: "undo"
        }
    }
}

enum ConfigRequest: Codable, Sendable {
    case read(Setting?)
    case edit(Setting, SettingEdit, revision: Int)

    static func parse(_ arguments: ArraySlice<String>) throws -> Self {
        var args = arguments
        let usage = AgentError("invalid_arguments", "See kiri config --help. Edits require --rev from config get.")
        let action = args.popFirst() ?? "list"
        if action == "list" && args.isEmpty { return .read(nil) }
        guard let name = args.popFirst() else { throw usage }
        if name == "screenCapture" {
            throw AgentError(
                "invalid_arguments",
                "Check screenCapture with kiri status. Only a person can change it in macOS System Settings.")
        }
        guard let key = Setting(rawValue: name) else { throw usage }
        if action == "get" && args.isEmpty { return .read(key) }
        let edit: SettingEdit
        switch action {
        case "set":
            guard let raw = args.popFirst() else { throw usage }
            edit = .set(try key.parse(raw))
        case "reset": edit = .reset
        case "undo": edit = .undo
        default: throw usage
        }
        guard args.popFirst() == "--rev", let raw = args.popFirst(), let revision = Int(raw),
            revision >= 0, args.isEmpty
        else { throw usage }
        return .edit(key, edit, revision: revision)
    }
}

// The app's opt-out takes precedence. A system grant alone must never override it.
struct CaptureAccess {
    let agentEnabled: Bool
    let screenCapture: Bool

    var blocker: AgentError? {
        if !agentEnabled {
            return AgentError("agent_disabled", "Allow Agent Screenshots is off in Kiri. Respect the person's choice.")
        }
        if !screenCapture {
            return AgentError(
                "permission_required",
                "Only a person can grant Kiri screen access in System Settings. Existing PNGs need no screen access.")
        }
        return nil
    }

    var status: [String: Any] {
        var fields: [String: Any] = [
            "agentEnabled": agentEnabled, "screenCapture": screenCapture, "agentCaptureReady": blocker == nil,
        ]
        fields["humanAction"] = blocker?.humanAction
        return fields
    }
}

// A missing saved value follows the default. Undo must preserve that distinction
// even if the previous explicit value happened to equal the default.
struct SettingState: Codable {
    let key: Setting
    let revision: Int
    let saved: SettingValue?
    var previous: SettingValue?
    var canUndo = false

    var value: SettingValue { saved ?? key.fallback }

    func choice(after edit: SettingEdit) throws -> SettingValue? {
        switch edit {
        case .set(let proposed): return proposed
        case .reset: return nil
        case .undo:
            guard canUndo else { throw AgentError("nothing_to_undo", "No previous change to \(key.rawValue).") }
            return previous
        }
    }

    func applying(_ edit: SettingEdit) throws -> SettingState {
        var next = SettingState(key: key, revision: revision + 1, saved: try choice(after: edit))
        if case .undo = edit { return next }
        next.previous = saved
        next.canUndo = true
        return next
    }
}

// Only the running app commits edits. Both the panel and XPC use this main-actor
// transaction, including registration, conflict checks and per-setting history.
@MainActor final class Configuration {
    typealias Object = AgentCLI.Object
    private let defaults: UserDefaults
    private let register: (Shortcut) -> Bool
    private let activeShortcut: () -> Shortcut?
    private let screenAccess: () -> Bool

    init(
        defaults: UserDefaults, register: @escaping (Shortcut) -> Bool,
        activeShortcut: @escaping () -> Shortcut?, screenAccess: @escaping () -> Bool
    ) {
        self.defaults = defaults
        self.register = register
        self.activeShortcut = activeShortcut
        self.screenAccess = screenAccess
    }

    static func savedShortcut(in defaults: UserDefaults) -> Shortcut? {
        guard let data = defaults.data(forKey: "shortcut") else { return nil }
        return try? JSONDecoder().decode(Shortcut.self, from: data)
    }

    var agentEnabled: Bool { !defaults.bool(forKey: "agentCaptureDisabled") }
    var captureAccess: CaptureAccess {
        CaptureAccess(agentEnabled: agentEnabled, screenCapture: screenAccess())
    }

    func state(_ key: Setting) -> SettingState {
        // Keep the original preferences authoritative, including an existing opt-out.
        let saved: SettingValue?
        switch key {
        case .shortcut: saved = Self.savedShortcut(in: defaults).map(SettingValue.shortcut)
        case .agentEnabled:
            saved = defaults.object(forKey: "agentCaptureDisabled") == nil ? nil : .agentEnabled(agentEnabled)
        }
        if let data = defaults.data(forKey: "history.\(key.rawValue)"),
            let last = try? JSONDecoder().decode(SettingState.self, from: data), last.key == key
        {
            if last.saved == saved { return last }
            // A legacy writer changed the preference. Discard the obsolete undo target.
            return SettingState(key: key, revision: last.revision + 1, saved: saved)
        }
        return SettingState(key: key, revision: 0, saved: saved)
    }

    func describe(_ key: Setting) -> Object {
        let current = state(key)
        var item = key.specification
        item["revision"] = current.revision
        item["saved"] = current.saved?.json ?? NSNull()
        item["source"] = current.saved == nil ? "default" : "user"
        item["value"] = current.value.json
        item["canUndo"] = current.canUndo
        if current.canUndo {
            item["undo"] =
                [
                    "value": (current.previous ?? key.fallback).json,
                    "source": current.previous == nil ? "default" : "user",
                ] as Object
        }
        switch key {
        case .shortcut:
            if let active = activeShortcut() {
                item["effective"] = active.name
            } else {
                item["effective"] = NSNull()
                item["pending"] = "Resolve the shortcut conflict in Kiri or choose another combination."
            }
        case .agentEnabled:
            let access = captureAccess
            item["screenCapture"] = access.screenCapture
            item["requiresApprovalToEnable"] = !access.agentEnabled
            item["effective"] = access.blocker == nil
            item["humanAction"] = access.blocker?.humanAction
            if access.agentEnabled { item["pending"] = access.blocker?.message }
        }
        return item
    }

    func respond(to request: ConfigRequest) throws -> Object {
        switch request {
        case .read(nil): return ["settings": Setting.allCases.map(describe)]
        case .read(let key?): return ["setting": describe(key)]
        case .edit(let key, let edit, let revision):
            let changed = try apply(edit, to: key, revision: revision, fromPanel: false)
            return ["action": edit.name, "inputRevision": revision, "changed": changed, "setting": describe(key)]
        }
    }

    @discardableResult
    func apply(_ edit: SettingEdit, to key: Setting, revision: Int, fromPanel: Bool) throws -> Bool {
        let before = state(key)
        guard revision == before.revision else {
            throw AgentError("stale_revision", "Review kiri config get \(key.rawValue) before retrying.")
        }
        let after = try before.applying(edit)
        let changed = after.saved != before.saved
        let history = try JSONEncoder().encode(after)
        switch (key, after.value) {
        case (.shortcut, .shortcut(let shortcut)):
            if !fromPanel, case .set = edit, Shortcut.parse(shortcut.name) != shortcut {
                throw AgentError("invalid_arguments", "Invalid shortcut.")
            }
            let data = try JSONEncoder().encode(shortcut)
            guard register(shortcut) else {
                throw AgentError(
                    "shortcut_unavailable", "\(shortcut.name) is in use. Free it or choose another shortcut.")
            }
            if changed { defaults.set(after.saved == nil ? nil : data, forKey: "shortcut") }
        case (.agentEnabled, .agentEnabled(let enabled)):
            guard fromPanel || !enabled || agentEnabled else {
                throw AgentError(
                    "approval_required", "Ask the person to use Allow Agent Screenshots or its options in Kiri.")
            }
            if changed { defaults.set(after.saved == nil ? nil : !enabled, forKey: "agentCaptureDisabled") }
        default: throw AgentError("invalid_arguments", "Value does not match the setting.")
        }
        if changed { defaults.set(history, forKey: "history.\(key.rawValue)") }
        return changed
    }
}
