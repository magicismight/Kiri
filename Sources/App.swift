import AppKit
import Carbon.HIToolbox

#if !TESTING
    @main
#endif
@MainActor final class App: NSObject, NSApplicationDelegate {
    static let shared = App()
    var shortcut = Shortcut.read()
    var preferences: ShortcutPanel?
    var hotkey: EventHotKeyRef?
    var session: Session?
    var permission: PermissionPanel?
    var busy = false

    static func main() {
        let app = NSApplication.shared
        app.delegate = shared
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                MainActor.assumeIsolated { App.shared.start() }
                return noErr
            }, 1, &spec, nil, nil)
        if status != noErr || !register(shortcut) {
            showPreferences()
        } else if !CommandLine.arguments.contains("--login") && CGPreflightScreenCaptureAccess() {
            showPreferences()
        } else if !CGPreflightScreenCaptureAccess()
            && (!CommandLine.arguments.contains("--login") || !UserDefaults.standard.bool(forKey: "welcomed"))
        {
            UserDefaults.standard.set(true, forKey: "welcomed")
            requestAccess()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screenChanged), name: NSWorkspace.screensDidSleepNotification, object: nil)
    }

    @objc func screenChanged() { session?.finish() }

    func register(_ proposed: Shortcut) -> Bool {
        if hotkey != nil && proposed == shortcut { return true }
        var candidate: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4b69_7269, id: proposed.code ^ (proposed.modifiers << 8))
        guard
            RegisterEventHotKey(
                proposed.code, proposed.modifiers, id, GetApplicationEventTarget(),
                UInt32(kEventHotKeyExclusive), &candidate) == noErr, let candidate
        else { return false }
        if let hotkey { UnregisterEventHotKey(hotkey) }
        hotkey = candidate
        shortcut = proposed
        UserDefaults.standard.set(try? JSONEncoder().encode(proposed), forKey: "shortcut")
        return true
    }

    @objc func showPreferences() {
        session?.finish()
        permission?.orderOut(nil)
        if preferences == nil { preferences = ShortcutPanel() }
        preferences?.present()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPreferences()
        return false
    }

    func requestAccess() {
        if permission?.isVisible == true {
            permission?.makeKeyAndOrderFront(nil)
            return
        }
        if permission == nil {
            permission = PermissionPanel()
            permission?.onGranted = { [weak self] in self?.start() }
        }
        permission?.present()
    }

    func start() {
        guard !busy, NSApp.modalWindow == nil else { return }
        if let session {
            session.finish()
            return
        }
        preferences?.orderOut(nil)
        guard CGPreflightScreenCaptureAccess() else {
            requestAccess()
            return
        }
        permission?.orderOut(nil)
        busy = true
        Task {
            defer { busy = false }
            do {
                let screens = try await Display.capture()
                guard !screens.isEmpty else { return }
                let editor = Session(screens)
                session = editor
                editor.show()
            } catch {
                if !CGPreflightScreenCaptureAccess() {
                    requestAccess()
                } else {
                    NSApp.activate()
                    NSAlert(error: error).runModal()
                }
            }
        }
    }
}
