import Foundation
import OSLog

enum SkillRegistration {
    private static let sourceKey = "registeredSkillSource"
    private static let skills = ["install-kiri", "kiri-screenshot"]

    static func registerIfNeeded(
        app: URL = Bundle.main.bundleURL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
        claudeConfig: String? = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"],
        defaults: UserDefaults = .standard
    ) {
        let source = app.appending(path: "Contents/Resources/Skills")
        guard defaults.string(forKey: sourceKey) != source.path else { return }
        let files = FileManager.default
        // Links into a mounted disk image would break when the user ejects it.
        guard (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == false,
            skills.allSatisfy({ files.isReadableFile(atPath: source.appending(path: "\($0)/SKILL.md").path) })
        else { return }

        let claude = claudeConfig.flatMap { $0.isEmpty ? nil : URL(filePath: $0, relativeTo: home) }
            ?? home.appending(path: ".claude")
        let roots = [home.appending(path: ".agents/skills"), claude.appending(path: "skills")]
        var completed = true
        for root in roots {
            for name in skills {
                let destination = root.appending(component: name)
                do {
                    try files.createDirectory(at: root, withIntermediateDirectories: true)
                    try files.createSymbolicLink(at: destination, withDestinationURL: source.appending(component: name))
                } catch CocoaError.fileWriteFileExists {
                    continue
                } catch {
                    completed = false
                    Logger(subsystem: "io.github.magicismight.Kiri", category: "Skills")
                        .error("Could not register \(name, privacy: .public): \(error)")
                }
            }
        }
        if completed { defaults.set(source.path, forKey: sourceKey) }
    }
}
