import AppKit

// macOS can relaunch Kiri outside the login agent after screen capture approval.
let path = CommandLine.arguments[1]
let instances = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.magicismight.Kiri")
    .filter { $0.bundleURL?.path == path }
if instances.isEmpty { exit(0) }
// Older builds cannot veto termination, so leave them running with any window visible.
if Bundle(path: path)?.infoDictionary?["KiriProtectsActiveCapture"] as? Bool != true {
    let pids = Set(instances.map(\.processIdentifier))
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]],
        !windows.contains(where: { pids.contains($0[kCGWindowOwnerPID as String] as? Int32 ?? -1) })
    else {
        print("Close Kiri’s windows before updating this version.")
        exit(1)
    }
}
for app in instances {
    guard app.terminate() else { exit(1) }
    let deadline = Date().addingTimeInterval(5)
    while !app.isTerminated && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if !app.isTerminated {
        print("Kiri is still running. The installation is unchanged.")
        exit(1)
    }
}
