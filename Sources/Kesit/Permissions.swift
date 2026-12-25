import AppKit
import CoreGraphics

/// Screen Recording, the one permission the app needs. macOS asks the person; the app can only point the way.
@MainActor
enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    /// The first time, macOS shows its own prompt and puts Kesit in the list; after that the app explains where the
    /// switch is. Returns whether a capture can start now.
    static func requireScreenRecording() -> Bool {
        if screenRecording { return true }
        if !ask() { explain() }
        return screenRecording
    }

    /// Lets macOS ask. It does so once; false when it has asked before.
    static func ask() -> Bool {
        let asked = UserDefaults.standard.bool(forKey: "askedForScreenRecording")
        UserDefaults.standard.set(true, forKey: "askedForScreenRecording")
        _ = CGRequestScreenCaptureAccess()
        return !asked
    }

    /// What a Kesit that starts now would be told. One that runs doesn't always notice that the switch was turned.
    static func newProcessIsAllowed() async -> Bool { await HelperProcess.run(["-EkranIzni", "sor"], limit: 10)?.code == 0 }

    /// The helper's side of it. It asks macOS and never the person.
    nonisolated static func answerIfAsked(_ arguments: [String]) {
        guard arguments.count == 3, arguments[1] == "-EkranIzni" else { return }
        HelperProcess.end(CGPreflightScreenCaptureAccess() ? 0 : 1)
    }

    private static func explain() {
        let alert = NSAlert()
        alert.messageText = L.permissionTitle
        alert.informativeText = L.permissionText
        alert.addButton(withTitle: L.openSystemSettings)
        alert.addButton(withTitle: L.relaunch)
        alert.addButton(withTitle: L.cancel)
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(settingsPage)
        case .alertSecondButtonReturn: relaunch()
        default: break
        }
    }

    /// Starts a new copy of the app and quits this one: a running app doesn't always notice a new permission.
    static func relaunch() {
        // From the Settings process: the one to start again is the menu bar app.
        if let askParent = HotKeys.shared.askParent { return askParent("yeniden") }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.5; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
