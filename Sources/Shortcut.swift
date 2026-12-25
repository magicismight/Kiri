import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let name: String
    static let standard = Shortcut(code: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | cmdKey), name: "⌃⌘A")

    static func read() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "shortcut"),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return .standard }
        return value
    }

    @MainActor static func from(_ e: NSEvent) -> Self? {
        let f = e.modifierFlags
        guard !f.intersection([.control, .option, .command]).isEmpty,
            let key = e.characters(byApplyingModifiers: [])?.uppercased(),
            key.count == 1, key.range(of: "^[A-Z0-9]$", options: .regularExpression) != nil
        else { return nil }
        var mask: UInt32 = 0
        var label = ""
        let keys: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"),
            (.command, cmdKey, "⌘"),
        ]
        for (flag, value, glyph) in keys where f.contains(flag) {
            mask |= UInt32(value)
            label += glyph
        }
        return Shortcut(code: UInt32(e.keyCode), modifiers: mask, name: label + key)
    }
}

@MainActor final class ShortcutPanel: NSPanel {
    let record = NSButton()
    let detail = NSTextField(wrappingLabelWithString: "")
    let retry = NSButton()
    var recording = false
    override var canBecomeKey: Bool { true }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 344, height: 172), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Kiri"
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let label = NSTextField(labelWithString: "截图快捷键")
        label.frame = NSRect(x: 20, y: 124, width: 108, height: 20)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        record.frame = NSRect(x: 145, y: 116, width: 181, height: 36)
        record.bezelStyle = .rounded
        record.controlSize = .large
        record.target = self
        record.action = #selector(begin)
        record.toolTip = "录入新快捷键"
        detail.frame = NSRect(x: 20, y: 55, width: 304, height: 49)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        retry.frame = NSRect(x: 16, y: 15, width: 84, height: 30)
        retry.title = "重试"
        retry.bezelStyle = .rounded
        retry.target = self
        retry.action = #selector(tryAgain)
        let reset = NSButton(title: "恢复默认", target: self, action: #selector(resetKey))
        reset.frame = NSRect(x: 112, y: 15, width: 94, height: 30)
        let capture = NSButton(title: "立即截图", target: self, action: #selector(shoot))
        capture.frame = NSRect(x: 215, y: 15, width: 111, height: 30)
        capture.keyEquivalent = "\r"
        for item in [label, record, detail, retry, reset, capture] { contentView?.addSubview(item) }
    }

    func present() {
        update(conflict: App.shared.hotkey == nil ? App.shared.shortcut : nil)
        center()
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func update(conflict: Shortcut? = nil) {
        recording = false
        record.title = App.shared.shortcut.name
        retry.isHidden = App.shared.hotkey != nil
        if let conflict {
            detail.stringValue = "\(conflict.name) 已占用。点上方改键，或清除原应用绑定。\nShottr → Settings → Hotkeys → Area → ×"
        } else {
            detail.stringValue = "点按快捷键即可更改。"
        }
    }

    @objc func begin() {
        recording = true
        record.title = "请按快捷键…"
        detail.stringValue = "⌃、⌥ 或 ⌘ 搭配字母或数字。Esc 取消。"
    }

    override func sendEvent(_ event: NSEvent) {
        if recording, event.type == .keyDown {
            if event.keyCode == 53 {
                update(conflict: App.shared.hotkey == nil ? App.shared.shortcut : nil)
            } else if let key = Shortcut.from(event) {
                apply(key)
            } else {
                NSSound.beep()
            }
            return
        }
        super.sendEvent(event)
    }

    private func apply(_ key: Shortcut) { update(conflict: App.shared.register(key) ? nil : key) }
    @objc func tryAgain() { apply(App.shared.shortcut) }
    @objc func resetKey() { apply(.standard) }
    @objc func shoot() { App.shared.start() }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}
