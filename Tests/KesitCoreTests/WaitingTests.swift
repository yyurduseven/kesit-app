import Foundation
import Testing
@testable import KesitCore

/// Captures that could not be saved, and the room on the disk for those that go on for longer.
@Suite struct WaitingTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("KesitBekleyen-\(UUID().uuidString)", isDirectory: true)
    private var folder: URL { root.appendingPathComponent("Resimler", isDirectory: true) }
    private let recents: RecentCaptures

    init() throws {
        recents = RecentCaptures(folder: root.appendingPathComponent("Son", isDirectory: true), waiting: root.appendingPathComponent("Bekleyen", isDirectory: true))
        for place in [recents.folder, recents.waiting!] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
    }

    @discardableResult
    private func file(_ name: String, in place: URL, _ text: String? = nil) throws -> URL {
        let url = place.appendingPathComponent(name)
        try Data((text ?? name).utf8).write(to: url)
        return url
    }

    private func names(_ place: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []).sorted() }

    /// The one that could not be saved had its only copy among the last five, and the sixth capture after it deleted it.
    @Test func newCapturesNeverPushOutOneThatWaits() throws {
        let waiting = Capture(kind: .image, cached: try file("Kesit 1.png", in: recents.waiting!))
        recents.keep(waiting)
        for number in 1...8 { recents.keep(Capture(kind: .image, cached: try file("kopya \(number).png", in: recents.folder))) }
        recents.sweep()
        #expect(names(recents.waiting!) == ["Kesit 1.png"])
        // It doesn't take one of the five places either.
        #expect(recents.list().compactMap(\.file?.lastPathComponent) == ["kopya 8.png", "kopya 7.png", "kopya 6.png", "kopya 5.png", "kopya 4.png", "Kesit 1.png"])
        #expect(recents.list().filter(recents.waits).count == 1)
    }

    @Test func whatWaitsIsSavedWhenItCanBe() throws {
        let first = Capture(kind: .image, cached: try file("Kesit 1.png", in: recents.waiting!)), second = Capture(kind: .image, cached: try file("Kesit 2.png", in: recents.waiting!))
        recents.keep(first)
        recents.keep(second)
        // The folder's disk is not there: nothing changes.
        #expect(recents.saveWaiting(into: URL(fileURLWithPath: "/Volumes/KesitYok/Resimler")).isEmpty)
        #expect(names(recents.waiting!) == ["Kesit 1.png", "Kesit 2.png"])
        // One of the names is taken by then.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try file("Kesit 1.png", in: folder, "başka")
        let moves = recents.saveWaiting(into: folder)
        recents.noteSaved(moves)
        #expect(moves.count == 2 && names(recents.waiting!).isEmpty)
        #expect(names(folder) == ["Kesit 1 (2).png", "Kesit 1.png", "Kesit 2.png"])
        #expect(try String(contentsOf: folder.appendingPathComponent("Kesit 1.png"), encoding: .utf8) == "başka")
        let captures = recents.list()
        #expect(captures.count == 2 && captures.allSatisfy { !recents.waits($0) && $0.cached == nil })
        #expect(captures.first { $0.id == first.id }?.saved?.lastPathComponent == "Kesit 1 (2).png")
        #expect(recents.saveWaiting(into: folder).isEmpty)
    }

    /// The list may break or forget; the folder alone is enough.
    @Test func withoutTheListItIsSavedAllTheSame() throws {
        try file("Kesit 7.png", in: recents.waiting!)
        try Data("bozuk".utf8).write(to: recents.folder.appendingPathComponent("liste.json"))
        recents.sweep()
        #expect(recents.saveWaiting(into: folder).count == 1)
        #expect(names(folder) == ["Kesit 7.png"])
    }

    /// A saved capture was blurred and could not be saved again: later it takes the old one's place, which shows what is hidden.
    @Test func aDrawingTakesTheSavedFilesPlaceLater() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = try file("Kesit 3.png", in: folder, "açık")
        var capture = Capture(kind: .image, saved: saved)
        recents.keep(capture)
        capture.cached = try file("Kesit 4.png", in: recents.waiting!, "bulanık")
        recents.keep(capture)
        recents.noteSaved(recents.saveWaiting(into: folder))
        #expect(names(folder) == ["Kesit 3.png"])
        #expect(try String(contentsOf: saved, encoding: .utf8) == "bulanık")
        #expect(recents.list().map(\.saved) == [saved] && recents.list().first?.cached == nil)
    }

    @Test func aNewerVersionReplacesOnlyWhatItStandsFor() throws {
        let old = try file("Kesit 5.png", in: recents.waiting!)
        var capture = Capture(kind: .image, cached: old)
        recents.keep(capture)
        // Drawn on and only copied: the first is still to be saved.
        capture.cached = try file("kopya.png", in: recents.folder)
        recents.keep(capture)
        #expect(names(recents.waiting!) == ["Kesit 5.png"])
        // Drawn on and saved: the unsaved version goes.
        capture.cached = old
        recents.keep(capture)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        (capture.cached, capture.saved) = (nil, try file("Kesit 6.png", in: folder))
        recents.keep(capture)
        #expect(names(recents.waiting!).isEmpty)
    }

    /// A list that knows nothing of waiting is read as well.
    @Test func olderListsAreRead() throws {
        let copied = try file("kopya.png", in: recents.folder), id = UUID()
        try Data("[{\"id\":\"\(id.uuidString)\",\"kind\":\"image\",\"cached\":\"\(copied.absoluteString)\"}]".utf8).write(to: recents.folder.appendingPathComponent("liste.json"))
        #expect(recents.list().map(\.id) == [id] && !recents.waits(recents.list()[0]))
    }

    // MARK: Room on the disk

    @Test func aRecordingNeedsRoomToBeginAndSomeToEnd() {
        func space(_ usable: Int64, _ free: Int64? = nil) -> DiskSpace { DiskSpace(usable: usable * 1_000_000, free: (free ?? usable) * 1_000_000) }
        #expect(space(2000).isEnoughToBegin && !space(1999).isEnoughToBegin)
        #expect(space(500).isEnoughToGoOn && !space(499).isEnoughToGoOn)
        // Caches that macOS could clear count, but not when next to nothing is free at this moment.
        #expect(space(9000, 600).isEnoughToBegin && !space(9000, 400).isEnoughToBegin)
        #expect(space(9000, 200).isEnoughToGoOn && !space(9000, 199).isEnoughToGoOn)
        #expect(space(9000, 199).shown == 199_000_000)
    }

    @Test func asksTheDiskOfAFolderThatIsNotThereYet() throws {
        let here = try #require(DiskSpace(at: root)), later = try #require(DiskSpace(at: root.appendingPathComponent("yok/daha yok/video.mp4")))
        #expect(here.free > 0 && here.usable > 0 && abs(here.free - later.free) < 5_000_000_000)
    }

    /// A small disk of another kind, which has no answer to macOS's own question.
    @Test func asksADiskThatIsNotApples() throws {
        func hdiutil(_ arguments: String...) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        let image = root.appendingPathComponent("disk.dmg").path, disk = root.appendingPathComponent("disk", isDirectory: true)
        try #require(try hdiutil("create", "-size", "20m", "-fs", "MS-DOS", "-volname", "KESIT", image) == 0)
        try #require(try hdiutil("attach", "-nobrowse", "-mountpoint", disk.path, image) == 0)
        defer { _ = try? hdiutil("detach", "-force", disk.path) }
        let space = try #require(DiskSpace(at: disk))
        #expect(space.free > 10_000_000 && space.free < 25_000_000 && space.usable == space.free && !space.isEnoughToGoOn)
        // And a capture that waits gets there whole, or not at all.
        try file("sigan.png", in: recents.waiting!)
        #expect(recents.saveWaiting(into: disk).count == 1 && FileManager.default.fileExists(atPath: disk.appendingPathComponent("sigan.png").path))
        try Data(count: 40_000_000).write(to: recents.waiting!.appendingPathComponent("sigmayan.png"))
        #expect(recents.saveWaiting(into: disk).isEmpty)
        #expect(names(recents.waiting!) == ["sigmayan.png"] && !names(disk).contains("sigmayan.png"))
    }
}
