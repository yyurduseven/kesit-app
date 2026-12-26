import AppKit
import Testing
@testable import KesitLook

/// The colors of small writing, against every window they stand in.
@MainActor
struct ToneTests {
    /// A window's ground is white on macOS 26 and a light gray before; dark ones are 0x1E or 0x32.
    private static let light = [NSColor.white, NSColor(srgbRed: 0.925, green: 0.925, blue: 0.925, alpha: 1)]
    private static let dark = [NSColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1), NSColor(srgbRed: 0.196, green: 0.196, blue: 0.196, alpha: 1)]

    private func least(_ color: NSColor, isDark: Bool) throws -> Double {
        var least = Double.infinity
        try #require(NSAppearance(named: isDark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
            for ground in (isDark ? Self.dark : Self.light) + [.windowBackgroundColor] { least = min(least, Contrast.ratio(Contrast.over(color, ground), ground)) }
        }
        return least
    }

    @Test func smallWritingIsReadable() throws {
        // As the windows use them: the color finds its own shade.
        for color in [Tone.warning, Tone.good, Tone.quiet, Tone.link, Tone.recording] {
            #expect(try least(color, isDark: false) >= Contrast.text, "\(color)")
            #expect(try least(color, isDark: true) >= Contrast.text, "\(color)")
        }
    }

    /// 7 is what WCAG asks of those who want more.
    @Test func increasedContrastGoesFurther() throws {
        for tone in Tone.tones {
            let usual = try least(tone.shade(.aqua), isDark: false), more = try least(tone.shade(.accessibilityHighContrastAqua), isDark: false)
            #expect(more > usual && more >= 7, "\(tone.name): \(usual), \(more)")
            #expect(try least(tone.shade(.accessibilityHighContrastDarkAqua), isDark: true) >= least(tone.shade(.darkAqua), isDark: true), "\(tone.name)")
        }
    }

    /// Why they are here at all: if macOS's own ever do, these can go.
    @Test func macOSsOwnColorsAreTooLightForText() throws {
        for color in [NSColor.systemOrange, .systemGreen, .secondaryLabelColor] { #expect(try least(color, isDark: false) < Contrast.text) }
    }

    /// The symbol of a chosen tool on the Mac's color, whichever the person has chosen.
    @Test func inkIsSeenOnEveryAccent() {
        for accent in [NSColor.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray, .controlAccentColor] {
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    #expect(Contrast.ratio(Contrast.ink(on: accent, needs: Contrast.mark), accent) >= Contrast.mark, "\(accent)")
                }
            }
        }
        #expect(Contrast.ink(on: .systemYellow, needs: Contrast.mark) == .black && Contrast.ink(on: .systemBlue, needs: Contrast.mark) == .white)
    }
}
