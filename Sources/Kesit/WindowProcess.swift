import AppKit
import KesitCore

/// Drawing and Settings run in a short-lived copy of the app. AppKit keeps what a window with controls needed (fonts,
/// control art, color tables: some 40 MB) for as long as the process lives, whatever the app does; a process that ends
/// gives all of it back. The menu bar app stays small, and the two talk in lines of text over pipes.
@MainActor
final class WindowProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private(set) var isRunning = false
    var processID: pid_t { process.processIdentifier }

    /// `onEnd` gets the exit code, or -1 after a crash: macOS gives the signal's number as the code then, and 10 to 12 are
    /// signals too. Both are called on the main thread.
    init?(_ arguments: [String], program: URL? = nil, onLine: @escaping @MainActor (String) -> Void, onEnd: @escaping @MainActor (WindowProcess, Int32) -> Void) {
        guard let executable = program ?? Bundle.main.executableURL else { return nil }
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        self.onEnd = onEnd
        Self.readLines(output.fileHandleForReading, onLine: onLine, onEnd: {
            self.hasSaidAll = true
            self.endIfOver()
        })
        process.terminationHandler = { process in
            let code = process.terminationReason == .exit ? process.terminationStatus : -1
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isRunning = false
                    self.code = code
                    self.endIfOver()
                    // Should something keep the pipe open, the end is told all the same.
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        self.hasSaidAll = true
                        self.endIfOver()
                    }
                }
            }
        }
        do { try process.run() } catch {
            Log.app.error("Window process: \(error.localizedDescription, privacy: .public)")
            output.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        isRunning = true
    }

    private var onEnd: ((WindowProcess, Int32) -> Void)?
    private var code: Int32?
    private var hasSaidAll = false

    /// macOS tells of a process's end and of its last words in no particular order. On a busy Mac the end came first one time
    /// in three, and a film that was whole would have been called lost.
    private func endIfOver() {
        guard let code, hasSaidAll, let onEnd else { return }
        self.onEnd = nil
        output.fileHandleForReading.readabilityHandler = nil
        onEnd(self, code)
    }

    func send(_ line: String) {
        guard isRunning else { return }
        try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Whole lines, in order, on the main thread; `onEnd` when the other side is gone.
    fileprivate static func readLines(_ handle: FileHandle, onLine: @escaping @MainActor (String) -> Void, onEnd: @escaping @MainActor () -> Void) {
        let buffer = LineBuffer()
        handle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            let lines = buffer.add(data)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    lines.forEach(onLine)
                    if data.isEmpty { onEnd() }
                }
            }
        }
    }
}

/// Used by one pipe's reader only, one call at a time.
private final class LineBuffer: @unchecked Sendable {
    private var rest = Data()

    func add(_ data: Data) -> [String] {
        rest.append(data)
        var lines: [String] = []
        while let end = rest.firstIndex(of: 10) {
            lines.append(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
            rest = Data(rest[(end + 1)...])
        }
        return lines
    }
}

/// The picture to draw on, read while AppKit starts up beside it: a whole screen's PNG takes as long as the rest together.
enum EarlyPicture {
    private final class Box: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        var picture: (image: CGImage, scale: CGFloat)?
    }

    private static let box = Box()

    /// Called first thing in the drawing's process.
    static func beginIfAsked(_ arguments: [String]) {
        guard let place = arguments.firstIndex(of: "-Cizim"), arguments.indices.contains(place + 1) else { return }
        let file = URL(fileURLWithPath: arguments[place + 1])
        DispatchQueue.global(qos: .userInteractive).async {
            box.picture = PNG.read(file)
            box.done.signal()
        }
        DispatchQueue.global(qos: .userInteractive).async { BarSymbols.load() }
    }

    static func wait() -> (image: CGImage, scale: CGFloat)? {
        box.done.wait()
        return box.picture
    }
}

/// The other end: what the short-lived copy does.
@MainActor
enum WindowChild {
    static func say(_ line: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
    }

    /// When the menu bar app is gone its windows go too.
    private static func listen(_ onLine: @escaping @MainActor (String) -> Void) {
        WindowProcess.readLines(.standardInput, onLine: onLine, onEnd: { exit(0) })
    }

    // MARK: Drawing

    /// Exit codes for how the drawing ended.
    static let endings: [Int32: Editor.Ending] = [10: .copy, 11: .save, 12: .cancel]

    /// The drawing's small picture, beside the drawing itself.
    nonisolated static func smallPicture(for result: URL) -> URL { result.appendingPathExtension("kucuk") }

    /// `waits`: get everything ready and show it only when told "goster".
    static func editorArguments(file: URL, screen: NSScreen, origin: CGPoint?, result: URL, waits: Bool) -> [String] {
        ["-Cizim", file.path, "-Ekran", "\(screen.displayID)", "-Yer", origin.map { "nokta \($0.x) \($0.y)" } ?? "orta", "-Sonuc", result.path,
         "-Bekle", waits ? "evet" : "yok"]
    }

    private static var editor: Editor?

    static func runEditor(_ defaults: UserDefaults) {
        guard let result = defaults.string(forKey: "Sonuc"), let (image, scale) = EarlyPicture.wait(),
              let screen = NSScreen.screens.first(where: { Int($0.displayID) == defaults.integer(forKey: "Ekran") }) ?? NSScreen.main else { exit(1) }
        let place = (defaults.string(forKey: "Yer") ?? "").split(separator: " ").dropFirst().compactMap { Double($0) }
        let origin = place.count == 2 ? CGPoint(x: place[0], y: place[1]) : nil
        let editor = Editor(image: image, scale: scale, screen: screen, origin: origin) { ending, drawn in
            if ending != .cancel {
                let file = URL(fileURLWithPath: result)
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard let drawn, let small = PNG.thumbnail(drawn, side: Thumbnails.side), PNG.write(small, scale: 1, to: smallPicture(for: file)),
                      PNG.write(drawn, scale: scale, to: file) else { return false }
            }
            // At once, as the other helpers do: a crash while the process is taken apart would hide how the drawing ended.
            HelperProcess.end(endings.first { $0.value == ending }?.key ?? 1)
        }
        self.editor = editor
        var isOpen = false
        func tell() { say("cizim \(editor.markCount) \(editor.hasKeyboard ? 1 : 0)") }
        editor.onChange = { if editor.isReady { tell() } }
        editor.onKeyboard = { if isOpen { tell() } }
        func show() {
            editor.show()
            Task {
                // The first word goes out when a click or a key would really land here, not when the window was asked for.
                for _ in 0..<500 where !editor.isReady { try? await Task.sleep(for: .milliseconds(10)) }
                tell()
                isOpen = true
                editor.prepare()
            }
        }
        if defaults.string(forKey: "Bekle") == "evet" { editor.prepare() } else { show() }
        listen { line in
            let words = line.split(separator: " ")
            switch words.first {
            case "goster": show()
            case "bitir": if let code = words.last.flatMap({ Int32($0) }), let ending = endings[code] { editor.finish(ending) }
            // The measuring run's marks.
            case "ornek": editor.add([.arrow(from: CGPoint(x: 40, y: 40), to: CGPoint(x: 300, y: 200)), .blur(CGRect(x: 50, y: 220, width: 300, height: 60), seed: 3)])
            default: break
            }
        }
    }

    // MARK: Settings and the welcome

    private static var kept: SettingsWindow?

    static func run(_ kind: OwnWindow) {
        let settings = SettingsWindow(kind)
        kept = settings
        HotKeys.shared.askParent = { say($0) }
        listen { line in
            let words = line.split(separator: " ")
            switch words.first {
            case "one": settings.show()
            case "kapat": settings.close()
            case "cakisma":
                HotKeys.shared.clashes = Dictionary(words.dropFirst().compactMap { pair -> (Action, HotKeys.Clash)? in
                    let parts = pair.split(separator: "=")
                    guard parts.count == 2, let action = UInt32(parts[0]).flatMap(Action.init), let clash = HotKeys.Clash(rawValue: String(parts[1])) else { return nil }
                    return (action, clash)
                }, uniquingKeysWith: { first, _ in first })
                settings.refresh()
            default: break
            }
        }
        settings.onClose = { exit(0) }
        settings.show()
        // Kesit answers with "one" when it has given way.
        say("acildi")
        Task {
            for _ in 0..<150 where !settings.hasKeyboard { try? await Task.sleep(for: .milliseconds(10)) }
            say(settings.hasKeyboard ? "onde" : "arkada")
        }
    }
}

/// The windows of Kesit's own, by the argument their process gets.
enum OwnWindow: String, CaseIterable { case settings = "Ayarlar", welcome = "Karsilama" }

/// The Settings window, or the welcome, as the menu bar app sees it.
@MainActor
final class SettingsProcess {
    private var window: WindowProcess?
    private(set) var isOpen = false
    /// Whether the window came to the front with the keyboard; nil until it says so.
    private(set) var hasKeyboard: Bool?
    /// The app the person was in, which gets the front back afterwards.
    private var before: NSRunningApplication?
    var processID: pid_t? { window?.processID }
    /// The check runs an older Settings against the same steps.
    var program: URL?
    var onClosed: (() -> Void)?
    /// The welcome's button for Settings.
    var onSettings: (() -> Void)?
    private let kind: OwnWindow

    init(_ kind: OwnWindow = .settings) { self.kind = kind }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier { before = front }
        // macOS lets one app hand the front to another. The person has just clicked Kesit's menu, so Kesit may have it.
        NSApp.activate()
        if window != nil { return bringForward() }
        window = WindowProcess(["-" + kind.rawValue, "YES"], program: program, onLine: { [weak self] line in
            switch line {
            case "acildi":
                self?.isOpen = true
                self?.bringForward()
                self?.sendClashes()
            case "onde": self?.hasKeyboard = true
            case "arkada": self?.hasKeyboard = false
            // While the person types new keys, the old ones stay quiet.
            case "sustur": HotKeys.shared.suspend()
            case "yenile":
                AppSettings.reread()
                HotKeys.shared.registerAll()
                self?.sendClashes()
            case "yeniden": Permissions.relaunch()
            case "ayarlar": self?.onSettings?()
            default: break
            }
        }, onEnd: { [weak self] _, _ in
            self?.window = nil
            self?.isOpen = false
            self?.giveBack()
            AppSettings.reread()
            HotKeys.shared.registerAll()
            self?.onClosed?()
            Memory.releaseSoon()
        })
    }

    private func bringForward() {
        guard let window else { return }
        if let app = NSRunningApplication(processIdentifier: window.processID) { NSApp.yieldActivation(to: app) }
        window.send("one")
    }

    /// Kesit has no window to be active with: whoever closes Settings goes on where they were.
    private func giveBack() {
        guard NSApp.isActive, let before, !before.isTerminated else { return }
        NSApp.yieldActivation(to: before)
        before.activate(from: .current)
    }

    func close() { window?.send("kapat") }

    private func sendClashes() {
        HotKeys.shared.registerAll()
        window?.send("cakisma " + HotKeys.shared.clashes.map { "\($0.key.rawValue)=\($0.value.rawValue)" }.joined(separator: " "))
    }
}
