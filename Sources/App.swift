import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

#if !TESTING
    @main
#endif
@MainActor final class App: NSObject, NSApplicationDelegate {
    static let shared = App()
    var shortcut = Configuration.savedShortcut(in: .standard) ?? .standard
    lazy var configuration = Configuration(
        defaults: .standard,
        register: { [unowned self] in self.register($0) },
        activeShortcut: { [unowned self] in self.hotkey == nil ? nil : self.shortcut },
        screenAccess: { CGPreflightScreenCaptureAccess() })
    var preferences: ShortcutPanel?
    var hotkey: EventHotKeyRef?
    var session: Session?
    var permission: PermissionPanel?
    private var agent: AgentBridge?
    var busy = false
    private var captured = false

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if AgentCLI.handles(args) {
            Task { await AgentCLI.run(args) }
            CFRunLoopRun()
            return
        }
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
        let login = CommandLine.arguments.contains("--login")
        if login { agent = AgentBridge() }
        let defaults = UserDefaults.standard
        if status != noErr || !register(shortcut) {
            showPreferences()
        } else if CGPreflightScreenCaptureAccess() {
            if !login { showPreferences() }
        } else if !login || !defaults.bool(forKey: "shownSigningHelp") {
            requestAccess(retry: defaults.bool(forKey: "welcomed"))
            defaults.set(true, forKey: "shownSigningHelp")
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screenChanged), name: NSWorkspace.screensDidSleepNotification, object: nil)
    }

    @objc func screenChanged(_ notification: Notification) {
        // Only the full-screen picker depends on live screen coordinates.
        if notification.name == NSApplication.didChangeScreenParametersNotification,
            session?.editor != nil
        { return }
        session?.finish()
    }

    private func register(_ proposed: Shortcut) -> Bool {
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
        return true
    }

    @objc func showPreferences() {
        session?.finish()
        permission?.orderOut(nil)
        if preferences == nil { preferences = ShortcutPanel() }
        preferences?.present()
    }

    @objc func openImage() {
        guard !busy, session == nil, NSApp.modalWindow == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
            let screen = preferences?.screen ?? NSScreen.main, let first = NSScreen.screens.first
        else { return }
        do {
            let editor = try Session(file: url, viewport: screen.frame.flip(first.frame.height))
            preferences?.orderOut(nil)
            permission?.orderOut(nil)
            session = editor
            editor.show(on: screen)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t open this image."
            alert.informativeText = "Choose a PNG of up to 128 megapixels."
            alert.runModal()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if session != nil || busy { return false }
        if hotkey != nil && !captured && !CGPreflightScreenCaptureAccess() {
            requestAccess()
        } else {
            showPreferences()
        }
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        permission?.dismissIfGranted()
        if preferences?.isVisible == true { preferences?.refresh(.agentEnabled) }
        preferences?.retryIfNeeded()
    }

    func requestAccess(retry: Bool = false) {
        if permission == nil {
            permission = PermissionPanel()
            permission?.onTrial = { [weak self] in self?.start(trial: true) }
        }
        permission?.present(retry: retry)
    }

    func start(trial: Bool = false) {
        guard !busy, NSApp.modalWindow == nil else { return }
        if let session {
            session.finish()
            return
        }
        let fromPanel = preferences?.isVisible == true || permission?.isVisible == true
        preferences?.orderOut(nil)
        // A running process can still report its pre-grant state. A user-initiated
        // trial must exercise the real capture API instead of looping on preflight.
        if !trial && !captured && permission?.isVisible != true && !CGPreflightScreenCaptureAccess() {
            requestAccess()
            return
        }
        permission?.orderOut(nil)
        busy = true
        Task {
            defer { busy = false }
            do {
                async let targets = WindowTarget.visible()
                let screens = try await Display.capture(excludingSelf: fromPanel)
                guard !screens.isEmpty else { return }
                captured = true
                let editor = await Session(screens, targets: targets)
                session = editor
                editor.show()
            } catch {
                let failure = error as NSError
                if failure.domain == SCStreamErrorDomain && failure.code == SCStreamError.userDeclined.rawValue
                    || !CGPreflightScreenCaptureAccess()
                {
                    captured = false
                    requestAccess(retry: true)
                } else {
                    NSApp.activate()
                    NSAlert(error: error).runModal()
                }
            }
        }
    }
}
