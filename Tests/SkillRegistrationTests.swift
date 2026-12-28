import Foundation

extension Smoke {
    static func exerciseSkillRegistration() throws {
        let files = FileManager.default
        let suite = "Kiri.skills.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let temp = files.temporaryDirectory.appending(component: suite)
        defer {
            try? files.removeItem(at: temp)
            defaults.removePersistentDomain(forName: suite)
        }
        let app = temp.appending(path: "Applications/Kiri.app")
        let source = app.appending(path: "Contents/Resources/Skills")
        let home = temp.appending(path: "Mac User")
        let codex = home.appending(path: ".agents/skills")
        let claude = home.appending(path: ".claude/skills")
        let names = ["install-kiri", "kiri-screenshot"]
        for name in names {
            let folder = source.appending(component: name)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "SKILL.md"))
        }
        func launch(_ config: String? = nil) {
            SkillRegistration.registerIfNeeded(app: app, home: home, claudeConfig: config, defaults: defaults)
        }
        func checkLink(_ root: URL, _ name: String) throws {
            let target = try files.destinationOfSymbolicLink(atPath: root.appending(component: name).path)
            precondition(target == source.appending(component: name).path)
        }
        launch()
        for root in [codex, claude] {
            for name in names { try checkLink(root, name) }
        }
        precondition(!files.fileExists(atPath: home.appending(path: ".local/bin/kiri").path))
        let removed = codex.appending(path: "install-kiri")
        try files.removeItem(at: removed)
        launch()
        precondition(!files.fileExists(atPath: removed.path))

        defaults.removePersistentDomain(forName: suite)
        let custom = home.appending(path: "Custom Claude")
        let root = custom.appending(path: "skills")
        try files.createDirectory(at: removed, withIntermediateDirectories: true)
        let userFile = removed.appending(path: "SKILL.md")
        try Data([42]).write(to: userFile)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let existing = root.appending(path: "kiri-screenshot")
        try files.createSymbolicLink(atPath: existing.path, withDestinationPath: "user-skill")
        launch(custom.path)
        let userData = try Data(contentsOf: userFile)
        let target = try files.destinationOfSymbolicLink(atPath: existing.path)
        precondition(userData == Data([42]) && target == "user-skill")
        try checkLink(root, "install-kiri")
        try checkLink(codex, "kiri-screenshot")
        try files.removeItem(at: root.appending(path: "install-kiri"))
        launch(custom.path)
        precondition(!files.fileExists(atPath: root.appending(path: "install-kiri").path))
        print("Passed first-launch skill registration, custom Claude home and user-owned entries")
    }
}
