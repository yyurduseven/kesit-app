import AppKit
import KesitCore
import KesitWords

/// The way to Kesit Demo Editor, the program for demo videos that lies inside Kesit.app. Its recorder runs as a child of Kesit and
/// so under Kesit's permission; its editor opens as an app of its own. Nothing of either stays in the menu bar app.
@MainActor
final class FilmProcess {
    static var app: URL? {
        let place = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Kesit Demo Editor.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: place.path) ? place : nil
    }

    /// macOS doesn't look inside an app for others. Until it has opened the editor once, or been told of it, a double click on
    /// a film finds no app for it, also after each update.
    static func makeEditorKnown() {
        guard let app else { return }
        let status = LSRegisterURL(app as CFURL, false)
        if status != noErr { Log.app.error("Film editor not registered: \(status)") }
    }

    static func newProject(in folder: URL) -> URL {
        FileNaming.freeURL(in: folder, name: FileNaming.name(for: Date(), prefix: L.filmFile), ext: "kesitfilm")
    }

    /// The recording inside a film's folder.
    static func video(of project: URL) -> URL { project.appendingPathComponent("kayit.mov") }

    let project: URL
    private(set) var began: Date?
    private var process: WindowProcess?

    /// `area` counts from the screen's top left, in points; nil takes the whole screen. `onStart` comes when the first
    /// picture can be recorded, `onEnd` once, with whether the recording is whole.
    init?(project: URL, screen: NSScreen, area: CGRect?, sound: AppSettings.Sound, onlyProcess: pid_t? = nil, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor (Bool, String?) -> Void) {
        self.project = project
        guard let program = Self.app?.appendingPathComponent("Contents/MacOS/KesitTanitim") else { return nil }
        let voice = switch sound {
        case .off: "off"
        case .system: "system"
        case .microphone: "microphone"
        }
        var arguments = ["-Kaydet", project.path, "-Ekran", "\(screen.displayID)", "-Ses", voice, "-Disinda", Bundle.main.bundleIdentifier ?? "com.kend.kesit"]
        if let area { arguments += ["-Alan", "\(area.minX),\(area.minY),\(area.width),\(area.height)"] }
        if let onlyProcess { arguments += ["-YalnizSurec", "\(onlyProcess)"] }
        // What goes wrong there is told here, so in Kesit's language, also when the person chose one for Kesit alone.
        arguments += ["-AppleLanguages", Words.isTurkish ? "(tr)" : "(en)"]
        process = WindowProcess(arguments, program: program, onLine: { [weak self] line in
            guard let self else { return }
            let words = line.split(separator: " ", maxSplits: 1).map(String.init)
            switch words.first {
            case "basladi":
                began = Date()
                onStart()
            case "bitti":
                Log.app.notice("Film recorded: \(line, privacy: .public)")
                over(true, nil)
            case "hata": over(false, words.count > 1 ? words[1] : nil)
            default: break
            }
        }, onEnd: { [weak self] _, _ in self?.tell() })
        self.onEnd = onEnd
        if process == nil { return nil }
    }

    private var onEnd: (@MainActor (Bool, String?) -> Void)?
    private var outcome: (isWhole: Bool, why: String?)?

    /// Told when the recorder's process is gone as well: the editor is the same program, and macOS might hand the film to a
    /// recorder that is just closing.
    private func over(_ isWhole: Bool, _ why: String?) {
        guard outcome == nil else { return }
        outcome = (isWhole, why)
        Task {
            try? await Task.sleep(for: .seconds(5))
            tell()
        }
    }

    private func tell() {
        guard let onEnd else { return }
        self.onEnd = nil
        onEnd(outcome?.isWhole ?? false, outcome?.why)
    }

    var duration: TimeInterval { began.map { Date().timeIntervalSince($0) } ?? 0 }

    func stop() { process?.send("bitir") }

    static func edit(_ project: URL) {
        guard let app else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([project], withApplicationAt: app, configuration: configuration) { _, error in
            if let error { Log.app.error("Film editor: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
