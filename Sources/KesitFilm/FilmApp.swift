import AppKit
import SwiftUI

/// The program around the editor. It runs in a process of its own: `-Kaydet` records (started by Kesit, whose permission
/// it works under), without arguments it opens recordings for editing.
public enum FilmApp {
    @MainActor
    public static func main(_ arguments: [String]) {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        func value(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        func folder(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

        if let path = value("-Kaydet") {
            app.setActivationPolicy(.prohibited)
            app.delegate = handingOver
            RecordingRun.start(FilmProject(folder: folder(path)), arguments: arguments)
            return app.run()
        }
        // -Duzen <project>: saves the edit the editor would begin with, for a script to change. -Uret <project> <seconds>: a made-up recording. -Disa <project> <file> [preset]: writes a film without a window.
        // -Say <file>: counts a film's pictures. -Gorunum <folder>: draws the editor into PNG files.
        if let path = value("-Uret") { return job { print(try await MadeUp.record(FilmProject(folder: folder(path)), seconds: Double(arguments.last ?? "") ?? 10)) } }
        if let path = value("-Disa"), let target = arguments.firstIndex(of: "-Disa").flatMap({ $0 + 2 < arguments.count ? arguments[$0 + 2] : nil }) {
            return job {
                let project = FilmProject(folder: folder(path)), model = try await FilmModel(project: project)
                var edit = model.edit
                let preset = FilmPreset.all.first { $0.id == arguments.last }
                if let preset { edit.format = preset.format }
                let report = try await FilmExporter(project: project, edit: edit, needsSound: preset?.isPreview == true).export(to: URL(fileURLWithPath: target))
                print(String(format: "kare %d, film %.2f sn, yazma %.2f sn", report.frames, report.length, report.took))
            }
        }
        if let path = value("-Duzen") {
            return job {
                let project = FilmProject(folder: folder(path)), model = try await FilmModel(project: project)
                try project.save(project.firstEdit(duration: model.duration))
            }
        }
        if let path = value("-Say") { return job { print(try await FilmCount.count(URL(fileURLWithPath: path)).description) } }
        if let path = value("-Gorunum") { return job { try await FilmSnapshots.draw(to: folder(path)) } }

        let delegate = EditorDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// An application doesn't keep its delegate.
    @MainActor private static let handingOver = HandingOver()

    /// Runs one job without a window and ends.
    @MainActor
    private static func job(_ work: @escaping @MainActor () async throws -> Void) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.delegate = handingOver
        Task {
            do { try await work() } catch {
                print("HATA \(error.localizedDescription) \(error)")
                exit(1)
            }
            exit(0)
        }
        NSApplication.shared.run()
    }
}

/// A recording, controlled over the pipes by the app that started it: `bitir` on the input ends it, and so does a closed
/// input, so nothing goes on recording after Kesit is gone.
@MainActor
enum RecordingRun {
    private static var recorder: FilmRecorder?
    private static var project: FilmProject?
    private static var isEnding = false

    static func start(_ project: FilmProject, arguments: [String]) {
        func value(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        let numbers = (value("-Alan") ?? "").split(separator: ",").compactMap { Double($0) }
        let request = FilmRecorder.Request(
            display: value("-Ekran").flatMap(UInt32.init) ?? CGMainDisplayID(), area: numbers.count == 4 ? CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) : nil,
            sound: value("-Ses").flatMap(FilmRecorder.Sound.init) ?? .off, leftOut: (value("-Disinda") ?? "").split(separator: ",").map(String.init), onlyProcess: value("-YalnizSurec").flatMap(pid_t.init))
        let recorder = FilmRecorder(project: project) { Task { @MainActor in end() } }
        self.recorder = recorder
        self.project = project
        Task {
            do {
                try await recorder.start(request)
                say("basladi")
            } catch { await giveUp(project, error) }
        }
        Thread.detachNewThread { @Sendable in
            while let line = readLine() { if line == "bitir" { break } }
            Task { @MainActor in end() }
        }
    }

    private static func end() {
        guard !isEnding, let recorder, let project else { return }
        isEnding = true
        Task {
            do {
                let outcome = try await recorder.finish()
                say(String(format: "bitti %d %d %.3f %d", outcome.frames, outcome.clicks, outcome.duration, outcome.missed))
                // At once: Kesit opens the editor when this process is gone, and the usual end takes a third of a second.
                // Everything is written by now.
                _exit(0)
            } catch { await giveUp(project, error) }
        }
    }

    private static func giveUp(_ project: FilmProject, _ error: any Error) async {
        project.discardIfEmpty()
        let part = await project.opens() ? " " + T.partKept : ""
        say("hata " + (error.localizedDescription + part).replacingOccurrences(of: "\n", with: " "))
        _exit(1)
    }

    /// After Kesit has crashed nobody listens. The kind of `write` that raises an exception then ended here, before `_exit`,
    /// and the recorder stayed in memory for good.
    private static func say(_ line: String) { try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) }
}

/// The recorder is the editor's program too, so a film that is double-clicked during a recording may be handed to it. Without
/// an answer AppKit says in an alert that it can't open such files, and as long as nobody sees and closes that alert, the
/// recording doesn't end. The film goes on to an editor of its own.
@MainActor
final class HandingOver: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        let configuration = NSWorkspace.OpenConfiguration()
        // Otherwise it would come straight back.
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.open(urls, withApplicationAt: Bundle.main.bundleURL, configuration: configuration)
        // To hand it a file macOS has made an app with an icon in the Dock of it, and brought it to the front.
        application.setActivationPolicy(.prohibited)
    }
}

@MainActor
final class EditorDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var window: NSWindow?
    private var model: FilmModel?
    private var asked = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = menu()
        exports.onFailure = { name, why in
            let alert = NSAlert()
            alert.messageText = T.exportFailed
            alert.informativeText = "\(name): \(why)"
            alert.addButton(withTitle: T.ok)
            NSApp.activate()
            alert.runModal()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started without a recording: ask for one.
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !asked { openPanel() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        asked = true
        guard let url = urls.first(where: { $0.pathExtension == FilmProject.ext }) else { return }
        Task { await open(url) }
    }

    private func open(_ url: URL) async {
        // The program was closing and only finished a film: it stays, and the film is finished all the same.
        if isWaitingToEnd {
            isWaitingToEnd = false
            NSApp.reply(toApplicationShouldTerminate: false)
        }
        do {
            // Another film while one is open takes its place.
            model?.pause()
            guard mayLeave() else { return }
            let model = try await FilmModel(project: FilmProject(folder: url)), renderer = try FilmRenderer(folder: url)
            if let old = self.model { exports.leave(old) }
            self.model = model
            let window = window ?? makeWindow()
            window.title = url.deletingPathExtension().lastPathComponent
            window.contentView = NSHostingView(rootView: EditorView(model: model, preview: AnyView(LivePreview(model: model, renderer: renderer))))
            self.window = window
            givesUp = false
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } catch {
            let alert = NSAlert()
            alert.messageText = T.openFailed
            alert.informativeText = T.openFailedText
            alert.addButton(withTitle: T.ok)
            alert.runModal()
            if window == nil { NSApp.terminate(nil) }
        }
    }

    private func makeWindow() -> NSWindow {
        let window = KeyWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = CGSize(width: 920, height: 600)
        window.delegate = self
        window.onKey = { [weak self] event in self?.model.map { EditorKeys.press(event, in: $0) } ?? false }
        window.center()
        window.setFrameAutosaveName("Tanitim")
        return window
    }

    @objc private func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: FilmProject.ext, conformingTo: .package) ?? .package]
        asked = true
        if panel.runModal() == .OK, let url = panel.url { Task { await open(url) } } else if window == nil { NSApp.terminate(nil) }
    }

    @objc private func undo() { model?.undo() }
    @objc private func redo() { model?.redo() }
    @objc private func export() { model?.export() }
    @objc private func addZoom() { model.map { $0.addZoom(at: $0.time) } }
    @objc private func deleteZoom() { model?.deleteSelected() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(deleteZoom): model?.selected != nil
        case #selector(undo), #selector(redo), #selector(export), #selector(addZoom): model != nil
        default: true
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private let exports = FilmExports()
    private var isWaitingToEnd = false

    /// Saves what was changed. Should that fail (the film is gone, the disk is full), the person decides.
    private func mayLeave() -> Bool {
        model?.save()
        guard let model, model.hasUnsaved, !givesUp else { return true }
        let alert = NSAlert()
        alert.messageText = T.saveFailed
        alert.informativeText = T.saveFailedText
        alert.addButton(withTitle: T.keepOpen)
        alert.addButton(withTitle: T.closeAnyway)
        givesUp = alert.runModal() == .alertSecondButtonReturn
        return givesUp
    }

    /// Asked once for a film: closing the window ends the program, which would ask again.
    private var givesUp = false

    func windowShouldClose(_ sender: NSWindow) -> Bool { mayLeave() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard mayLeave() else { return .terminateCancel }
        if let model { exports.leave(model) }
        guard !exports.isEmpty else { return .terminateNow }
        // Closed while it was still writing: every film is finished first, then the memory goes back.
        isWaitingToEnd = true
        Task {
            while !exports.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard isWaitingToEnd else { return }
            isWaitingToEnd = false
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            bar.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ target: AnyObject?, shift: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            if shift { item.keyEquivalentModifierMask = [.command, .shift] }
            return item
        }
        add(T.appName, [item(T.quit, #selector(NSApplication.terminate(_:)), "q", NSApp)])
        add(T.file, [item(T.open, #selector(openPanel), "o", self), item(T.export, #selector(export), "s", self), item(T.close, #selector(NSWindow.performClose(_:)), "w", nil)])
        add(T.edit, [item(T.undo, #selector(undo), "z", self), item(T.redo, #selector(redo), "z", self, shift: true), .separator(),
                     item(T.addZoom, #selector(addZoom), "e", self), item(T.deleteZoom, #selector(deleteZoom), "", self)])
        return bar
    }
}

/// The editor's window: its keys come before those of what stands in it.
final class KeyWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, EditorKeys.areOurs(in: self, navigates: NSApp.isFullKeyboardAccessEnabled), onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

private struct LivePreview: NSViewRepresentable {
    let model: FilmModel
    let renderer: FilmRenderer
    func makeNSView(context: Context) -> FilmPreviewView { FilmPreviewView(model: model, renderer: renderer) }
    func updateNSView(_ view: FilmPreviewView, context: Context) {}
}
