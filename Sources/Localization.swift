import Foundation

@MainActor enum L10n {
    static let languages = [
        ("en", "English"), ("de", "Deutsch"), ("es", "Español"), ("fr", "Français"),
        ("id", "Bahasa Indonesia"), ("it", "Italiano"), ("nl", "Nederlands"), ("pl", "Polski"),
        ("pt-BR", "Português (Brasil)"), ("tr", "Türkçe"), ("vi", "Tiếng Việt"), ("ru", "Русский"),
        ("he", "עברית"), ("ar", "العربية"), ("fa", "فارسی"), ("hi", "हिन्दी"), ("th", "ไทย"),
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("ja", "日本語"), ("ko", "한국어"),
    ]
    static let preference = "interfaceLanguage"
    private(set) static var overrideCode: String?
    private(set) static var code = "en"
    private(set) static var rtl = false
    private(set) static var bundle = resources("en")

    static func resources(_ code: String) -> Bundle? {
        #if TESTING
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources")
        #else
            guard let root = Bundle.main.resourceURL else { return nil }
        #endif
        return Bundle(url: root.appendingPathComponent("\(code).lproj"))
    }

    static func resolve(_ preferred: [String]) -> String {
        Bundle.preferredLocalizations(from: languages.map(\.0), forPreferences: preferred).first ?? "en"
    }

    static func select(_ code: String?, in defaults: UserDefaults) {
        defaults.set(code, forKey: preference)
        load(from: defaults)
    }

    @discardableResult static func load(from defaults: UserDefaults = .standard) -> Bool {
        let saved = defaults.string(forKey: preference)
        overrideCode = languages.first { $0.0 == saved }?.0
        let next = overrideCode ?? resolve(Locale.preferredLanguages)
        guard next != code else { return false }
        code = next
        bundle = resources(code)
        rtl = Locale.Language(identifier: code).characterDirection == .rightToLeft
        return true
    }

    static func leftToRight(_ value: String) -> String { rtl ? "\u{2066}\(value)\u{2069}" : value }
}

@MainActor func L(_ key: String, _ argument: String? = nil) -> String {
    let text = L10n.bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    guard let argument else { return text }
    return text.replacingOccurrences(of: "%@", with: argument)
}
