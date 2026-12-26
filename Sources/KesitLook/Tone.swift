import AppKit

/// The colors of small writing in Kesit's windows. macOS's own orange and green are made for symbols and large areas: on a
/// light window they reach 2.3 and 2.2 where text needs 4.5 (Contrast.swift), and its secondary gray reaches 3.9. These are
/// darker there; on a dark window macOS's are bright enough. With Increase Contrast on, all of them go further.
public struct Tone: Sendable {
    /// Something is wrong, or needs the person.
    public static let warning = tones[0].color
    /// Something is as it should be.
    public static let good = tones[1].color
    /// What explains, beside or below the rest.
    public static let quiet = tones[2].color
    /// Leads to a page in the browser.
    public static let link = tones[3].color
    /// The time beside the recording's red icon in the menu bar.
    public static let recording = tones[4].color

    static let tones = [
        Tone(name: "warning", light: hex(0xA34A00), more: hex(0x7A3600), dark: .systemOrange, darkMore: .systemOrange),
        Tone(name: "good", light: hex(0x18702F), more: hex(0x0F5221), dark: .systemGreen, darkMore: .systemGreen),
        Tone(name: "quiet", light: hex(0x666666), more: hex(0x454545), dark: hex(0xA0A0A0), darkMore: hex(0xC8C8C8)),
        Tone(name: "link", light: hex(0x0059B8), more: hex(0x00418A), dark: .linkColor, darkMore: .linkColor),
        Tone(name: "recording", light: hex(0xC9211E), more: hex(0x941210), dark: hex(0xFF6961), darkMore: hex(0xFF8A84)),
    ]

    let name: String
    /// On a light window and on a dark one, each also with Increase Contrast.
    let light, more, dark, darkMore: NSColor

    /// macOS makes the two looks with more contrast only while the person has them on.
    func shade(_ look: NSAppearance.Name?) -> NSColor {
        switch look {
        case .darkAqua: dark
        case .accessibilityHighContrastDarkAqua: darkMore
        case .accessibilityHighContrastAqua: more
        default: light
        }
    }

    private var color: NSColor {
        NSColor(name: "Kesit.\(name)") { shade($0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])) }
    }

    private static func hex(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}
