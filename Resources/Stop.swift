import AppKit

// macOS can relaunch Kiri outside the login agent after screen capture approval.
let path = CommandLine.arguments[1]
let instances = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.magicismight.Kiri")
    .filter { $0.bundleURL?.path == path }
if instances.isEmpty { exit(0) }
guard
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
else {
    print("Could not check for an active capture.")
    exit(1)
}
for app in instances {
    if windows.contains(where: { window in
        guard window[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier else { return false }
        return window[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue + 1
            || ["Preview", "Edit Screenshot", "Crop Screenshot"].contains(window[kCGWindowName as String] as? String ?? "")
    }) {
        print("Finish the current capture before updating Kiri.")
        exit(1)
    }
}
for app in instances {
    app.terminate()
    let deadline = Date().addingTimeInterval(5)
    while !app.isTerminated && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if !app.isTerminated {
        print("Kiri is still running. The installation is unchanged.")
        exit(1)
    }
}
