import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let name: String
    static let standard = Shortcut(code: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | cmdKey), name: "⌃⌘A")

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.code == rhs.code && lhs.modifiers == rhs.modifiers
    }

    private static let modifiersInOrder: [(NSEvent.ModifierFlags, Int, String, [String])] = [
        (.control, controlKey, "⌃", ["ctrl", "control"]),
        (.option, optionKey, "⌥", ["opt", "option", "alt"]),
        (.shift, shiftKey, "⇧", ["shift"]),
        (.command, cmdKey, "⌘", ["cmd", "command"]),
    ]
    private static let codes: [String: Int] = [
        "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E,
        "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J,
        "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O,
        "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
        "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y,
        "Z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8,
        "9": kVK_ANSI_9,
    ]

    static func parse(_ text: String) -> Self? {
        var parts = text.contains("+") ? text.components(separatedBy: "+") : text.map(String.init)
        guard let key = parts.popLast()?.uppercased(), let code = codes[key] else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for part in parts {
            guard let flag = modifiersInOrder.first(where: { $0.2 == part || $0.3.contains(part.lowercased()) })?.0,
                !flags.contains(flag)
            else { return nil }
            flags.insert(flag)
        }
        return make(key: key, code: UInt32(code), flags: flags)
    }

    @MainActor static func from(_ e: NSEvent) -> Self? {
        guard let key = e.characters(byApplyingModifiers: [])?.uppercased(), codes[key] != nil else { return nil }
        return make(key: key, code: UInt32(e.keyCode), flags: e.modifierFlags)
    }

    var ansiShortcut: Self? {
        guard let key = Self.codes.first(where: { $0.value == Int(code) })?.key else { return nil }
        var flags: NSEvent.ModifierFlags = []
        for (flag, mask, _, _) in Self.modifiersInOrder where modifiers & UInt32(mask) != 0 {
            flags.insert(flag)
        }
        guard let shortcut = Self.make(key: key, code: code, flags: flags), shortcut.modifiers == modifiers
        else { return nil }
        return shortcut
    }

    private static func make(key: String, code: UInt32, flags: NSEvent.ModifierFlags) -> Self? {
        guard !flags.intersection([.control, .option, .command]).isEmpty else { return nil }
        var mask: UInt32 = 0
        var label = ""
        for (flag, value, glyph, _) in modifiersInOrder where flags.contains(flag) {
            mask |= UInt32(value)
            label += glyph
        }
        return Shortcut(code: code, modifiers: mask, name: label + key)
    }
}
