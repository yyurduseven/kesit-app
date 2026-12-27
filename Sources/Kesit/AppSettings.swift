import AppKit
import KesitCore
import OSLog
import ServiceManagement

enum Log {
    static let app = Logger(subsystem: "com.kend.kesit", category: "app")
}

/// The person's choices, in UserDefaults.
@MainActor
enum AppSettings {
    /// What a full-screen or window capture does; an area's menu item already says it.
    enum Result: String, CaseIterable {
        case both, copy, save
        var copies: Bool { self != .save }
        var saves: Bool { self != .copy }
    }

    enum Sound: String, CaseIterable { case off, system, microphone }

    /// The headless check puts others here while it turns something on and off: never the person's.
    static var defaults = UserDefaults.standard

    /// Picks up what the Settings window, a process of its own, has just written.
    static func reread() { CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication) }

    static var folder: URL {
        get {
            if let path = defaults.string(forKey: "folder") { return URL(fileURLWithPath: path, isDirectory: true) }
            let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
            return pictures.appendingPathComponent("Kesit", isDirectory: true)
        }
        set { defaults.set(newValue.path, forKey: "folder") }
    }

    static var fullScreenResult: Result {
        get { Result(rawValue: defaults.string(forKey: "fullScreenResult") ?? "") ?? .both }
        set { defaults.set(newValue.rawValue, forKey: "fullScreenResult") }
    }

    static var sound: Sound {
        get { Sound(rawValue: defaults.string(forKey: "sound") ?? "") ?? .off }
        set { defaults.set(newValue.rawValue, forKey: "sound") }
    }

    /// How many seconds the preview stays after a capture.
    static let previewChoices = [3, 10, 30]
    static var previewSeconds: Int {
        get { previewChoices.first { $0 == defaults.integer(forKey: "previewSeconds") } ?? previewChoices[0] }
        set { defaults.set(newValue, forKey: "previewSeconds") }
    }

    /// Whether the magnifier stands beside the pointer while an area is chosen. On until somebody turns it off.
    static var magnifier: Bool {
        get { defaults.object(forKey: "magnifier") == nil || defaults.bool(forKey: "magnifier") }
        set { defaults.set(newValue, forKey: "magnifier") }
    }

    /// The person's shortcuts by action; an action without an entry has its default.
    static func storedShortcut(_ key: String) -> Shortcut?? {
        guard let data = defaults.dictionary(forKey: "shortcuts")?[key] as? Data else { return nil }
        return try? JSONDecoder().decode(Shortcut?.self, from: data)
    }

    static func storeShortcut(_ shortcut: Shortcut?, _ key: String) {
        var all = defaults.dictionary(forKey: "shortcuts") ?? [:]
        all[key] = try? JSONEncoder().encode(shortcut)
        defaults.set(all, forKey: "shortcuts")
    }

    /// Open at login, through the system's login items (the person sees and can remove it in System Settings).
    static var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                Log.app.error("Login item change failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Whether the welcome window has still to come: nobody has said yet whether Kesit starts with the Mac.
    static var isNew: Bool { !defaults.bool(forKey: "openAtLoginDecided") }

    /// The answer of the welcome window. Asked once; Settings and System Settings change it later.
    static func decideAboutLogin(_ opens: Bool) {
        defaults.set(true, forKey: "openAtLoginDecided")
        if launchesAtLogin != opens { launchesAtLogin = opens }
        Log.app.notice("Opens at login: \(launchesAtLogin)")
    }

    /// What file names start with, before the date.
    static var filePrefix: String {
        get { defaults.string(forKey: "filePrefix") ?? L.appName }
        set { defaults.set(newValue, forKey: "filePrefix") }
    }

    /// What Kesit keeps for good, on this Mac. macOS may empty the caches, but never this.
    private static let support = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")).appendingPathComponent("com.kend.kesit", isDirectory: true)

    /// Copies kept for Recent Captures, and the captures that still have to be saved.
    static let recents: RecentCaptures = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return RecentCaptures(folder: caches.appendingPathComponent("com.kend.kesit/Son", isDirectory: true), waiting: support.appendingPathComponent("Bekleyen", isDirectory: true))
    }()

    /// On which days Kesit was used and how often: numbers only, in a file on this Mac. Nothing sends it anywhere.
    static let usage = UsageFile(support.appendingPathComponent("usage.json"))

    /// Only for who wants to know how much they use Kesit: `defaults write com.kend.kesit countsUse -bool YES`, or a file that
    /// is there already. Nobody else is counted.
    static var countsUse: Bool { defaults.bool(forKey: "countsUse") || FileManager.default.fileExists(atPath: usage.url.path) }

    /// A video or a film on its way, as the next Kesit finds it if this one ends in the middle.
    struct Recording: Codable, Equatable {
        var file: URL
        var sound = Sound.off.rawValue
        var began = Date()
        /// How many times a Kesit has begun to rescue it.
        var tries: Int?
        var isFilm: Bool { file.pathExtension == "kesitfilm" }
    }

    /// The headless check has one of its own.
    static var recordingMark = recents.folder.deletingLastPathComponent().appendingPathComponent("kayitta")

    /// There while something is being recorded or finished, and says what. An installation waits for it.
    static func markRecording(_ recordings: [Recording]) {
        guard !recordings.isEmpty else { return (try? FileManager.default.removeItem(at: recordingMark)) ?? () }
        try? FileManager.default.createDirectory(at: recordingMark.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(recordings).write(to: recordingMark, options: .atomic)
    }

    /// What a Kesit that ended suddenly was recording. The mark stays: each recording leaves it when it has been rescued
    /// (CaptureController.recover), so that a Kesit that ends in the middle of that leaves the rest to the next one.
    static func interrupted() -> [Recording] {
        (try? Data(contentsOf: recordingMark)).flatMap { try? JSONDecoder().decode([Recording].self, from: $0) } ?? []
    }
}

extension ProcessInfo {
    /// Seconds since macOS started this process.
    var sinceLaunch: Double {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, processIdentifier]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return 0 }
        let start = info.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1_000_000
    }
}

/// macOS keeps freed memory with the app for a while in case it is needed again. A capture is over in a moment and the
/// next may be hours away, so the app gives it back.
@MainActor
enum Memory {
    private static var pending: Task<Void, Never>?

    static func releaseSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            drainEventLoop()
            try? await Task.sleep(for: .milliseconds(200))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// AppKit frees what closed windows held when its event loop turns, and an idle app gets no events: without this one
    /// the last capture's screens (over 100 MB) stay until the person next clicks something of Kesit's.
    private static func drainEventLoop() {
        guard let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, subtype: 0, data1: 0, data2: 0) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// What Activity Monitor shows as the app's memory.
    static var footprint: UInt64 { info?.phys_footprint ?? 0 }

    /// How many pages of this process macOS had squeezed together and had to open again when they were needed.
    static var reopened: Int { Int(info?.decompressions ?? 0) }

    private static var info: task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info : nil
    }
}
