import AppKit

/// What goes by itself (the preview, a notice) may go before somebody has got to it. How long the preview stays is chosen in
/// Settings, and whoever works the Mac by listening or with a switch gets half a minute at least. Nothing is lost with it:
/// Recent Captures in the menu has the same capture and brings the preview back.
@MainActor
enum Patience {
    static let least: TimeInterval = 30

    static var isNeeded: Bool { NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled }

    static func time(_ usual: TimeInterval, isNeeded: Bool = Patience.isNeeded) -> TimeInterval { isNeeded ? max(usual, least) : usual }

    /// Says it to whoever listens: a window that takes no focus, which VoiceOver doesn't come by, or something that has changed
    /// where VoiceOver already is.
    static func say(_ words: [String?]) {
        // What was still to be said is about something that has changed since.
        hush()
        let words = words.compactMap { $0 }.joined(separator: ". ")
        onSay?(words)
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        // From the app and not from a view: so NSAccessibilityConstants.h wants it.
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// What changes with every press of a key is said when the keys rest: held down, they would cut off each sentence with the
    /// next.
    static func sayWhenStill(_ words: [String?]) {
        guard onSay != nil || NSWorkspace.shared.isVoiceOverEnabled else { return }
        later?.task.cancel()
        later = (words, Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { sayNow() }
        })
    }

    static func sayNow() { if let later { say(later.words) } }

    /// What it was about is gone.
    static func hush() {
        later?.task.cancel()
        later = nil
    }

    private static var later: (words: [String?], task: Task<Void, Never>)?

    /// The check hears it here, with VoiceOver off.
    static var onSay: ((String) -> Void)?
}
