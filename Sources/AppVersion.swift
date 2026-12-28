import Foundation

enum AppVersion {
    private static let bundle: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app" { return .main }
        // The CLI can start through a symlink outside the app bundle.
        let file = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let root = file?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return root.flatMap { Bundle(url: $0) } ?? .main
    }()

    static let current = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    static let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
}
