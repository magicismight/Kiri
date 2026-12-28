import AppKit

extension Smoke {
    @MainActor static func exerciseLanguages(_ screen: Display) throws {
        let suite = "Kiri.languages.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = L10n.code
        defer {
            defaults.set(previous, forKey: L10n.preference)
            L10n.load(from: defaults)
            defaults.removePersistentDomain(forName: suite)
        }
        func table(_ code: String) throws -> [String: String] {
            let file = L10n.resources(code)!.bundleURL.appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: file)
            return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: String]
        }
        let reference = try table("en")
        precondition(L10n.resolve(["zh-HK"]) == "zh-Hant" && L10n.resolve(["zh-CN"]) == "zh-Hans")
        precondition(L10n.resolve(["es-MX"]) == "es" && L10n.resolve(["xx"]) == "en")
        let config = Configuration(
            defaults: defaults, register: { _ in true }, activeShortcut: { .standard }, screenAccess: { false })
        let panel = SettingsPanel(configuration: config, defaults: defaults)
        func select(_ code: String?) {
            let menu = panel.language
            menu.select(menu.itemArray.first { !$0.isSeparatorItem && $0.representedObject as? String == code }!)
            precondition(menu.sendAction(menu.action, to: menu.target))
            precondition(defaults.string(forKey: L10n.preference) == code && L10n.overrideCode == code)
        }
        func checkLayout(_ body: NSView) {
            body.layoutSubtreeIfNeeded()
            let controls = body.subviews.filter { !$0.isHidden && !($0 is Canvas) && !($0 is NSBox) }
            for (index, view) in controls.enumerated() {
                precondition(body.bounds.contains(view.frame), L10n.code)
                precondition(!controls.dropFirst(index + 1).contains { $0.frame.intersects(view.frame) }, L10n.code)
                if let field = view as? NSTextField {
                    if field.cell?.wraps == true {
                        precondition(field.wrappedHeight(width: field.frame.width) <= field.frame.height + 1, L10n.code)
                    } else {
                        precondition(field.intrinsicContentSize.width <= field.frame.width + 1, L10n.code)
                        precondition(field.intrinsicContentSize.height <= field.frame.height + 1, L10n.code)
                    }
                } else if let button = view as? NSButton, button.isBordered {
                    precondition(button.intrinsicContentSize.width <= button.frame.width + 1, L10n.code)
                } else if view is AppTile || view is UpdateRow {
                    checkLayout(view)
                }
            }
        }
        for (code, _) in L10n.languages {
            let strings = try table(code)
            precondition(strings.keys == reference.keys, code)
            for (key, value) in strings {
                let slots = key.components(separatedBy: "%@").count
                precondition(!value.isEmpty && value.components(separatedBy: "%@").count == slots, code)
            }
            select(code)
            let rtl = ["ar", "fa", "he"].contains(code)
            precondition(L10n.code == code && L10n.rtl == rtl)
            precondition((panel.language.frame.midX < panel.contentView!.bounds.midX) == rtl)
            checkLayout(panel.contentView!)
            let updates = panel.updates
            let release = UpdateChecker.Result.available(
                version: "12.34.56", page: URL(string: "https://github.com/magicismight/Kiri/releases/tag/v12.34.56")!)
            for state in [UpdateRow.State.checking, .checked(.current), .checked(release), .checked(.failed), .idle] {
                updates.state = state
                checkLayout(updates)
                let actionable = state == .idle || state == .checked(release)
                precondition(updates.button.isHidden == !actionable && updates.button.isEnabled == actionable)
                guard actionable else { continue }
                precondition(updates.button.attributedTitle.size().width <= updates.button.frame.width, code)
                precondition((updates.button.frame.midX < updates.message.frame.midX) == rtl, code)
            }
            panel.update(conflict: .standard)
            checkLayout(panel.contentView!)
            panel.begin()
            checkLayout(panel.contentView!)
            panel.update(conflict: nil)
            let permission = PermissionPanel(hasAccess: { false })
            checkLayout(permission.contentView!)
            permission.close()

            let session = Session([screen])
            let crop = screen.rect.insetBy(dx: 100, dy: 100)
            session.art = Artwork(rect: crop)
            session.bar = Toolbar(session, inPreview: true)
            let editor = SnapshotEditor(
                canvas: Canvas(screen, session), toolbar: session.bar, layers: [screen],
                source: screen.rect, crop: crop, screen: nil)
            session.panels = [editor]
            editor.setContentSize(editor.contentMinSize)
            session.refresh()
            checkLayout(editor.contentView!)
            precondition((editor.dragButton.frame.midX > editor.contentView!.bounds.midX) == rtl)
            precondition(editor.canvas.viewport.contains(crop) && editor.viewMode.selectedSegment == 0)
            session.finish()
        }
        select(nil)
        precondition(L10n.code == L10n.resolve(Locale.preferredLanguages))
        print("Passed language selection, resource coverage, layout and RTL")
    }
}
