import Foundation
import KesitWords

/// A global keyboard shortcut: a virtual key code and Carbon modifier flags, as `RegisterEventHotKey` takes them.
public struct Shortcut: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    // Carbon's modifier bits (HIToolbox Events.h), so this file needs no Carbon import.
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12

    /// A shortcut needs at least one of ⌘, ⌥ or ⌃, or it would take an ordinary key from every app. The function
    /// keys do nothing on their own, so they may stand alone.
    public var isValid: Bool {
        modifiers & (Self.command | Self.option | Self.control) != 0 || Self.functionKeys.contains(keyCode)
    }

    /// ⌃⌥⇧⌘, in Apple's order.
    public var modifierSymbols: String {
        var text = ""
        if modifiers & Self.control != 0 { text += "⌃" }
        if modifiers & Self.option != 0 { text += "⌥" }
        if modifiers & Self.shift != 0 { text += "⇧" }
        if modifiers & Self.command != 0 { text += "⌘" }
        return text
    }

    /// The shortcut as text. `keyName` is what the current keyboard layout prints on the key, when it is known.
    public func display(keyName: String? = nil) -> String {
        modifierSymbols + (Self.fixedNames[keyCode] ?? keyName ?? Self.ansiNames[keyCode] ?? "#\(keyCode)")
    }

    /// The same to be heard, in words: "Option Command 5".
    public func spoken(keyName: String? = nil) -> String {
        let held = [(Self.control, Words.pick("Control", "Kontrol")), (Self.option, "Option"), (Self.shift, "Shift"), (Self.command, Words.pick("Command", "Komut"))]
        let key = Self.spokenNames[keyCode] ?? Self.fixedNames[keyCode] ?? keyName ?? Self.ansiNames[keyCode] ?? "\(keyCode)"
        return (held.filter { modifiers & $0.0 != 0 }.map(\.1) + [Self.spokenSigns[key] ?? key]).joined(separator: " ")
    }

    /// A lone comma is heard as a pause.
    static let spokenSigns: [String: String] = [
        ",": Words.pick("Comma", "Virgül"), ".": Words.pick("Period", "Nokta"), ";": Words.pick("Semicolon", "Noktalı Virgül"), ":": Words.pick("Colon", "İki Nokta"),
        "'": Words.pick("Apostrophe", "Kesme İşareti"), "\"": Words.pick("Quote", "Tırnak"), "`": Words.pick("Grave Accent", "Ters Kesme İşareti"),
        "-": Words.pick("Minus", "Eksi"), "+": Words.pick("Plus", "Artı"), "=": Words.pick("Equals", "Eşittir"), "*": Words.pick("Asterisk", "Yıldız"),
        "/": Words.pick("Slash", "Eğik Çizgi"), "\\": Words.pick("Backslash", "Ters Eğik Çizgi"), "<": Words.pick("Less Than", "Küçüktür"), "#": Words.pick("Number Sign", "Kare"),
        "[": Words.pick("Left Bracket", "Sol Köşeli Ayraç"), "]": Words.pick("Right Bracket", "Sağ Köşeli Ayraç"),
    ]

    /// The keys that `fixedNames` gives a sign, as they are called.
    static let spokenNames: [UInt32: String] = [
        36: "Return", 48: Words.pick("Tab", "Sekme"), 51: Words.pick("Delete", "Sil"), 53: "Escape", 76: "Enter", 117: Words.pick("Forward Delete", "İleri Sil"),
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        123: Words.pick("Left Arrow", "Sol Ok"), 124: Words.pick("Right Arrow", "Sağ Ok"), 125: Words.pick("Down Arrow", "Aşağı Ok"), 126: Words.pick("Up Arrow", "Yukarı Ok"),
    ]

    /// How a menu names a key without a letter of its own: AppKit's characters for the function keys and the arrows.
    public var menuKey: String? { Self.menuKeys[keyCode].flatMap(UnicodeScalar.init).map { String(Character($0)) } }

    static let menuKeys: [UInt32: UInt32] = [
        36: 0x0D, 48: 0x09, 49: 0x20, 51: 0x08, 53: 0x1B, 76: 0x03, 117: 0xF728, 115: 0xF729, 119: 0xF72B, 116: 0xF72C, 121: 0xF72D,
        126: 0xF700, 125: 0xF701, 123: 0xF702, 124: 0xF703,
        122: 0xF704, 120: 0xF705, 99: 0xF706, 118: 0xF707, 96: 0xF708, 97: 0xF709, 98: 0xF70A, 100: 0xF70B, 101: 0xF70C, 109: 0xF70D,
        103: 0xF70E, 111: 0xF70F, 105: 0xF710, 107: 0xF711, 113: 0xF712, 106: 0xF713, 64: 0xF714, 79: 0xF715, 80: 0xF716,
    ]

    static let functionKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80]

    /// Keys that are called the same on every layout.
    static let fixedNames: [UInt32: String] = [
        36: "↩", 48: "⇥", 49: Words.pick("Space", "Boşluk"), 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]

    /// The other keys by their place on an ANSI keyboard, for when the layout can't be asked.
    static let ansiNames: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E",
        15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-",
        28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 50: "`",
    ]
}
