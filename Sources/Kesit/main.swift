import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menu: StatusMenu?
    private var controller: CaptureController?
    private let settings = SettingsProcess()
    private let welcome = SettingsProcess(.welcome)
    /// Seconds from the start of the process until the icon was in the menu bar.
    private var menuCame = 0.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // -Cizimler <folder>: draws the app's views into PNG files without showing anything, for looking them over.
        if let folder = UserDefaults.standard.string(forKey: "Cizimler") {
            Snapshots.draw(to: URL(fileURLWithPath: folder, isDirectory: true))
            NSApp.terminate(nil)
            return
        }
        // -Sahneler <script>: Kesit at work on a made-up desktop, picture by picture, for the pages about it.
        if let script = UserDefaults.standard.string(forKey: "Sahneler") {
            Scenes.draw(URL(fileURLWithPath: script), scale: max(1, UserDefaults.standard.double(forKey: "Olcek")))
            NSApp.terminate(nil)
            return
        }
        // The app's own windows, each in a process that ends with it (WindowProcess.swift).
        if UserDefaults.standard.string(forKey: "Cizim") != nil { return WindowChild.runEditor(.standard) }
        for kind in OwnWindow.allCases where UserDefaults.standard.string(forKey: kind.rawValue) != nil { return WindowChild.run(kind) }
        let menu = StatusMenu(), controller = CaptureController(menu: menu)
        menuCame = ProcessInfo.processInfo.sinceLaunch
        self.menu = menu
        self.controller = controller
        menu.onAction = { [weak controller] in controller?.runFromMenu($0) }
        menu.onStop = { [weak controller] in controller?.stopRecording() }
        menu.onSettings = { [weak self] in self?.settings.show() }
        menu.onSaveWaiting = { [weak controller] in controller?.saveWaiting() }
        // The person may just have chosen a folder that can be written to.
        settings.onClosed = { [weak controller] in controller?.waiting.tryAgain() }
        welcome.onSettings = { [weak self] in self?.settings.show() }
        menu.onRecent = { [weak controller] in controller?.copyAgain($0) }
        menu.onOpenRecent = { [weak controller] in controller?.openRecent($0) }
        // -Denetim <folder>: checks what needs no window (Scripts/check).
        if let folder = UserDefaults.standard.string(forKey: "Denetim") {
            HeadlessCheck.run(controller: controller, menu: menu, folder: URL(fileURLWithPath: folder, isDirectory: true))
            return
        }
        begin(controller)
    }

    /// What the Kesit in the menu bar does and a check of it doesn't: count, take the shortcuts, and look for what was left
    /// unfinished.
    private func begin(_ controller: CaptureController) {
        if AppSettings.countsUse { controller.onUse = { AppSettings.usage.count($0, on: $1) } }
        controller.marksRecordings = true
        controller.takeOver(AppSettings.interrupted())
        HotKeys.shared.start { [weak controller] in controller?.run($0, key: $1) }
        Task {
            await getReady()
            Log.app.notice("Ready \(ProcessInfo.processInfo.sinceLaunch * 1000, format: .fixed(precision: 0)) ms after the start; the menu came after \(self.menuCame * 1000, format: .fixed(precision: 0))")
            await controller.recover()
            controller.waiting.begin()
            FilmProcess.makeEditorKnown()
            // Later, when the Mac has finished starting.
            try? await Task.sleep(for: .seconds(20))
            await TextProcess.readyOnce()
        }
        getReadyAgainAfterSleep()
        if AppSettings.isNew { welcome.show() }
        AppSettings.recents.sweep()
        quitWhenTold()
        Memory.releaseSoon()
        watchIconPlace()
    }

    /// What would otherwise make the person wait at the first selection: 0.4 s without it, 0.07 with it.
    private func getReady() async {
        await controller?.engine.prepare()
        SelectionOverlay.makeReady()
        Log.app.notice("Ready: \(SelectionOverlay.readyCount) windows, displays listed: \(self.controller?.engine.leavesOutOwnWindows ?? false)")
    }

    private var readyTask: Task<Void, Never>?

    /// When the screens wake or change, what Kesit knew of them is void, and the next selection would be a first one again.
    /// They settle over a second or two, with several notices; one preparation after the last of them is enough.
    private func getReadyAgainAfterSleep() {
        let again: @MainActor () -> Void = { [weak self] in
            self?.readyTask?.cancel()
            self?.readyTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { await self?.getReady() }
            }
        }
        layouts.append(LayoutWatch(again))
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.controller?.engine.forgetDisplays()
                again()
            }
        }
    }

    private var layouts: [LayoutWatch] = []

    private var quitSignal: (any DispatchSourceSignal)?

    /// `kill` on this process quits as the menu does, finishing a running video first. An Apple event goes to an app's
    /// name, and Kesit's helpers share it.
    private func quitWhenTold() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // From the event loop, not from this block: quitting waits for the running video inside `terminate`, and while a block
        // of the main queue runs no other one does, so the video would never be finished and Kesit would hang.
        source.setEventHandler { NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0) }
        source.resume()
        quitSignal = source
    }

    /// The icon needs a moment to find its place, at launch and when a screen comes or goes.
    private func watchIconPlace() {
        lookAtIcon()
        layouts.append(LayoutWatch { [weak self] in self?.lookAtIcon() })
    }

    private func lookAtIcon() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            controller?.checkIconPlace()
        }
    }

    /// Opening Kesit again while it runs shows Settings: the way in when the menu bar has no room for the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    /// The last thing counted is on its way to the file.
    func applicationWillTerminate(_ notification: Notification) { AppSettings.usage.finish() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller, controller.hasVideoAtWork else { return .terminateNow }
        Task {
            await controller.finishBeforeQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

// A window's process may end while it is being written to; that must not end this one.
signal(SIGPIPE, SIG_IGN)
// The menu bar app takes this signal itself, and its helpers would inherit that; for them it has to mean the end.
signal(SIGTERM, SIG_DFL)
Permissions.answerIfAsked(CommandLine.arguments)
Clipboard.runIfAsked(CommandLine.arguments)
PictureProcess.runIfAsked(CommandLine.arguments)
TextProcess.runIfAsked(CommandLine.arguments)
VideoProcess.runIfAsked(CommandLine.arguments)
EarlyPicture.beginIfAsked(CommandLine.arguments)
MainActor.assumeIsolated {
    HeadlessCheck.makeVideoIfAsked(CommandLine.arguments)
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
