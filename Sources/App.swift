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
    var preferences: SettingsPanel?
    private var panelExclusion: Task<Display.PanelExclusion, Error>?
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
        L10n.load()
        let app = NSApplication.shared
        app.delegate = shared
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                let delay = event.map { GetCurrentEventTime() - GetEventTime($0) } ?? 0
                MainActor.assumeIsolated { App.shared.start(timing: CaptureTiming(elapsed: delay)) }
                return noErr
            }, 1, &spec, nil, nil)
        let login = CommandLine.arguments.contains("--login")
        if login {
            agent = AgentBridge()
        } else {
            Task.detached(priority: .utility) { SkillRegistration.registerIfNeeded() }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(localeChanged), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screenChanged), name: NSWorkspace.screensDidSleepNotification, object: nil)
        let defaults = UserDefaults.standard
        let registered = status == noErr && register(shortcut)
        // AppKit can deliver an edit URL before didFinishLaunching.
        guard !busy, session == nil else { return }
        if !registered {
            showPreferences()
        } else if CGPreflightScreenCaptureAccess() {
            if !login { showPreferences() }
        } else if !login || !defaults.bool(forKey: "shownSigningHelp") {
            requestAccess(retry: defaults.bool(forKey: "welcomed"))
            defaults.set(true, forKey: "shownSigningHelp")
        }
    }

    @objc private func localeChanged() {
        guard session == nil, !busy, L10n.load() else { return }
        preferences?.localize()
        if permission?.isVisible != true { permission = nil }
    }

    @objc func screenChanged(_ notification: Notification) {
        panelExclusion = nil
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
        permission = nil
        localeChanged()
        if preferences == nil { preferences = SettingsPanel() }
        preferences?.present()
        panelExclusion = Task { try await Display.PanelExclusion() }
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
            present(try Session(file: url, viewport: screen.frame.flip(first.frame.height)), on: screen)
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Couldn’t open the image")
            alert.informativeText = L("Choose a PNG up to 128 megapixels")
            alert.runModal()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.count == 1, let link = EditLink(urls[0]), !busy, application.modalWindow == nil else { return }
        if let session {
            application.activate()
            (session.editor ?? session.currentPanel)?.makeKeyAndOrderFront(nil)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let review = try await Task.detached(priority: .userInitiated) { try link.load() }.value
                guard session == nil, let screen = preferences?.screen ?? NSScreen.main else { return }
                let editor = Session([review.display], sourceURL: review.file)
                editor.art = try Artwork(canvas: review.display.rect, marks: review.marks)
                present(editor, on: screen)
            } catch {
                application.activate()
                let alert = NSAlert()
                alert.messageText = L("Couldn’t open the image")
                alert.informativeText = L("Ask for a new edit link")
                alert.runModal()
            }
        }
    }

    private func present(_ editor: Session, on screen: NSScreen) {
        preferences?.orderOut(nil)
        permission?.orderOut(nil)
        session = editor
        editor.show(on: screen)
    }

    func quit() {
        guard !busy else { return }
        session?.finish()
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session == nil, !busy, sender.modalWindow == nil else { return .terminateCancel }
        if let write = Clipboard.pendingWrite(to: .general) {
            Task {
                await write.value
                sender.reply(toApplicationShouldTerminate: session == nil && !busy)
            }
            return .terminateLater
        }
        return .terminateNow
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
        localeChanged()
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

    func start(trial: Bool = false, timing: CaptureTiming = CaptureTiming()) {
        guard !busy, NSApp.modalWindow == nil else { return }
        if let session {
            if !NSApp.isActive {
                NSApp.activate()
                session.currentPanel?.makeKeyAndOrderFront(nil)
            }
            return
        }
        let fromPanel = preferences?.isVisible == true || permission?.isVisible == true
        timing.mark(fromPanel ? "panel" : "shortcut")
        preferences?.orderOut(nil)
        // Preflight can stay stale after the user grants access.
        if !trial && !captured && permission?.isVisible != true && !CGPreflightScreenCaptureAccess() {
            requestAccess()
            return
        }
        permission?.orderOut(nil)
        let exclusion = fromPanel ? panelExclusion ?? Task { try await Display.PanelExclusion() } : nil
        panelExclusion = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                async let images = Display.capture(excluding: exclusion?.value, timing: timing)
                async let windows = WindowTarget.visible()
                let targets = await windows
                timing.mark("window list ready")
                // Lazy control creation stalls the first mouse-up.
                let palette = Toolbar()
                timing.mark("toolbar ready")
                let screens = try await images
                guard !screens.isEmpty else { return }
                captured = true
                let editor = Session(screens, targets: targets)
                palette.attach(to: editor)
                timing.mark("session ready")
                session = editor
                editor.show(timing: timing)
                timing.mark("windows ordered")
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
