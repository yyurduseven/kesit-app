import Foundation
import Testing
@testable import KesitCore

@Suite struct UsageTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KesitKullanim-\(UUID().uuidString)", isDirectory: true)
    private var file: URL { folder.appendingPathComponent("com.kend.kesit/usage.json") }

    private static let paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Self.paris.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Whoever asked for the file may read it with a program of theirs, so its form is fixed to the letter.
    @Test func theFileHasAFixedForm() {
        var log = UsageLog()
        #expect(String(decoding: log.data, as: UTF8.self) == "{\"v\":1,\"days\":{}}")
        for _ in 1...3 { log.add(.capture, on: date(12, 25, 10), calendar: Self.paris) }
        #expect(String(decoding: log.data, as: UTF8.self) == "{\"v\":1,\"days\":{\"2026-12-25\":{\"capture\":3}}}")
        log.add(.record, on: date(12, 24, 23, 59), calendar: Self.paris)
        log.add(.copy, on: date(12, 25, 0), calendar: Self.paris)
        log.add(.annotate, on: date(12, 25, 0), calendar: Self.paris)
        #expect(String(decoding: log.data, as: UTF8.self) == "{\"v\":1,\"days\":{\"2026-12-24\":{\"record\":1},\"2026-12-25\":{\"annotate\":1,\"capture\":3,\"copy\":1}}}")
        #expect(UsageLog(log.data) == log)
        #expect(UsageLog.Action.allCases.map(\.rawValue) == ["capture", "record", "annotate", "copy"])
    }

    /// The day is the Mac's own, not Greenwich's.
    @Test func aDayEndsAtMidnightHere() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        #expect(UsageLog.day(date(12, 25, 0, 30), calendar: Self.paris) == "2026-12-25")
        #expect(UsageLog.day(date(12, 25, 23, 30), calendar: Self.paris) == "2026-12-25")
        #expect(UsageLog.day(date(12, 25, 23, 30), calendar: tokyo) == "2026-12-26")
    }

    @Test func ninetyDaysStay() {
        var log = UsageLog(days: ["2026-09-26": ["capture": 1], "2026-09-27": ["capture": 2], "2026-12-24": ["record": 1]])
        log.add(.capture, on: date(12, 25, 9), calendar: Self.paris)
        // 25 December and the 89 days before it.
        #expect(log.days.keys.sorted() == ["2026-09-27", "2026-12-24", "2026-12-25"])
        // Something from before does not come in again.
        log.add(.capture, on: date(9, 1, 9), now: date(12, 25, 9), calendar: Self.paris)
        #expect(log.days.count == 3)
    }

    @Test func countsIntoTheFile() throws {
        let usage = UsageFile(file)
        for _ in 1...20 { usage.count(.capture) }
        usage.count(.copy)
        usage.finish()
        let log = try #require(UsageLog(Data(contentsOf: file))), today = UsageLog.day(Date())
        #expect(log.days[today] == ["capture": 20, "copy": 1])
        // Another run goes on where this one ended.
        let again = UsageFile(file)
        again.count(.capture)
        again.finish()
        #expect(UsageLog(try Data(contentsOf: file))?.days[today] == ["capture": 21, "copy": 1])
        // Written in one step: no half file and no other one beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["usage.json"])
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aBrokenFileIsPutAside() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"v\":1,\"da".utf8).write(to: file)
        let usage = UsageFile(file)
        usage.count(.record)
        usage.finish()
        #expect(UsageLog(try Data(contentsOf: file))?.days == [UsageLog.day(Date()): ["record": 1]])
        #expect(try String(contentsOf: file.deletingLastPathComponent().appendingPathComponent("usage.bozuk.json"), encoding: .utf8) == "{\"v\":1,\"da")
        try? FileManager.default.removeItem(at: folder)
    }

    /// Nowhere to write: whoever counts neither waits nor hears of it.
    @Test func countingNeverHoldsAnythingUp() {
        let usage = UsageFile(URL(fileURLWithPath: "/System/Kesit/usage.json")), began = ContinuousClock.now
        for _ in 1...1000 { usage.count(.capture) }
        #expect(began.duration(to: .now) < .milliseconds(50))
        usage.finish()
        #expect(!FileManager.default.fileExists(atPath: "/System/Kesit/usage.json"))
    }
}
