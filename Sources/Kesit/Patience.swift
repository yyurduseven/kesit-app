import AppKit

/// What goes by itself (the preview, a notice) may go before somebody has got to it. How long the preview stays is chosen in
/// Settings, and whoever works the Mac by listening or with a switch gets half a minute at least. Nothing is lost with it:
/// Recent Captures in the menu has the same capture and brings the preview back.
@MainActor
enum Patience {
    static let least: TimeInterval = 30

    static var isNeeded: Bool { NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled }

    static func time(_ usual: TimeInterval, isNeeded: Bool = Patience.isNeeded) -> TimeInterval { isNeeded ? max(usual, least) : usual }

    /// Says it to whoever listens: these windows take no focus, so VoiceOver doesn't come by them.
    static func say(_ words: [String?], from view: NSView) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: view, notification: .announcementRequested,
                             userInfo: [.announcement: words.compactMap { $0 }.joined(separator: ". "), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
