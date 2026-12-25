import Foundation

/// On which days Kesit was used, and how often for what: dates and numbers, nothing about what was captured. It is a file on
/// this Mac, written only for who asks for it, and nothing sends it anywhere.
public struct UsageLog: Equatable, Sendable {
    public enum Action: String, CaseIterable, Sendable {
        /// A picture of the screen that was copied or saved, or an area whose text was read.
        case capture
        /// A video, or the recording of a film.
        case record
        /// A drawing on a capture that was finished, not given up.
        case annotate
        /// Something captured before, copied again: from the last captures, or the text in a picture.
        case copy
    }

    public static let version = 1
    /// Days in the file, today included.
    public static let kept = 90

    public private(set) var days: [String: [String: Int]]

    public init(days: [String: [String: Int]] = [:]) { self.days = days }

    /// "2026-12-25", in the Mac's own time zone, also after a journey; always the Gregorian year.
    public static func day(_ date: Date, calendar: Calendar? = nil) -> String {
        String(FileNaming.name(for: date, prefix: "", calendar: calendar ?? here).prefix(10))
    }

    private static var here: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    /// Adds to a day, and lets go of the days that are too long ago, counted from `now`.
    public mutating func add(_ action: Action, times: Int = 1, on date: Date, now: Date? = nil, calendar: Calendar? = nil) {
        guard times > 0 else { return }
        days[Self.day(date, calendar: calendar), default: [:]][action.rawValue, default: 0] += times
        let calendar = calendar ?? Self.here, first = calendar.date(byAdding: .day, value: 1 - Self.kept, to: now ?? date) ?? date
        // Written like this, dates sort by themselves.
        let oldest = Self.day(first, calendar: calendar)
        days = days.filter { $0.key >= oldest }
    }

    // MARK: The file

    /// Exactly {"v":1,"days":{"2026-12-25":{"capture":3}}}, days and actions in order.
    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let inside = (try? encoder.encode(days)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return Data("{\"v\":\(Self.version),\"days\":\(inside)}".utf8)
    }

    private struct Stored: Decodable {
        let v: Int
        let days: [String: [String: Int]]
    }

    /// Nil when it isn't such a file.
    public init?(_ data: Data) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.v == Self.version else { return nil }
        days = stored.days
    }
}

/// The counter's file. All of it happens one after the other on a queue of its own: whoever counts goes on at once, and
/// whatever goes wrong here is nobody else's trouble.
public final class UsageFile: @unchecked Sendable {
    public let url: URL
    private let queue = DispatchQueue(label: "kesit.kullanim", qos: .utility)
    /// Only touched on `queue`.
    private var log: UsageLog?

    public init(_ url: URL) { self.url = url }

    public func count(_ action: UsageLog.Action, on date: Date = Date()) {
        queue.async { self.change { $0.add(action, on: date, now: Date()) } }
    }

    /// Waits until everything counted so far is in the file. Before the app ends.
    public func finish() { queue.sync {} }

    private func change(_ change: (inout UsageLog) -> Void) {
        // Read once; after that this process is the only one that writes it.
        var next = log ?? read()
        change(&next)
        log = next
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? next.data.write(to: url, options: .atomic)
    }

    private func read() -> UsageLog {
        guard FileManager.default.fileExists(atPath: url.path) else { return UsageLog() }
        if let data = try? Data(contentsOf: url), let log = UsageLog(data) { return log }
        // Something else is in there. It is put aside, not thrown away.
        let aside = url.deletingPathExtension().appendingPathExtension("bozuk.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return UsageLog()
    }
}
