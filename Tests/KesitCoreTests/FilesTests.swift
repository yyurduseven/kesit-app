import CoreGraphics
import Foundation
import Testing
@testable import KesitCore

@Suite struct FilesTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("KesitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    @Test func names() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let date = Date(timeIntervalSince1970: 1_797_934_509)
        let name = FileNaming.name(for: date, calendar: calendar)
        #expect(name.wholeMatch(of: /Kesit \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d/) != nil)
        #expect(!name.contains(":") && !name.contains("/"))
    }

    @Test func namesStartWithWhatThePersonChose() {
        let date = Date(timeIntervalSince1970: 1_797_934_509)
        #expect(FileNaming.name(for: date, prefix: "Fatura").hasPrefix("Fatura 2026-12-22 "))
        #expect(FileNaming.name(for: date, prefix: "  ").hasPrefix("2026-12-22 "))
        #expect(FileNaming.usable("a/b:c") == "a-b-c")
        #expect(FileNaming.usable("..gizli ") == "gizli")
        #expect(FileNaming.usable(String(repeating: "ş", count: 300)).count == 60)
        // Another calendar on the Mac doesn't change the year.
        #expect(FileNaming.name(for: date).contains("2026-12-22"))
    }

    @Test func sweepsOnlyWhatNobodyKnows() throws {
        let recents = RecentCaptures(folder: folder)
        let known = Capture(kind: .image, cached: try file("bilinen.png"))
        recents.keep(known)
        try Data("k".utf8).write(to: recents.smallPicture(of: known))
        for leftover in ["yeni-1.png", "cizim-2.png", "cizim-2.png.kucuk", "kucuk-eski.png"] { _ = try file(leftover) }
        recents.sweep()
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == ["bilinen.png", recents.smallPicture(of: known).lastPathComponent, "liste.json"].sorted())
        #expect(recents.list().count == 1)
    }

    /// A list cut off half way, or of a later version, was taken for an empty one, and the sweep at the next launch deleted
    /// every copied capture and those that could not be saved.
    @Test(arguments: ["[{\"id\":\"4F", "", "{\"v\":2}"]) func aBrokenListLosesNoCapture(_ broken: String) throws {
        let recents = RecentCaptures(folder: folder), index = folder.appendingPathComponent("liste.json")
        let first = try file("Kesit 2026-12-24 10.00.00.png"), second = try file("Kesit 2026-12-24 11.00.00.png")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: first.path)
        for leftover in ["yeni-1.png", "cizim-2.png", "kucuk-eski.png"] { _ = try file(leftover) }
        try Data(broken.utf8).write(to: index)
        recents.sweep()
        #expect(recents.list().compactMap(\.file?.lastPathComponent) == [second, first].map(\.lastPathComponent))
        #expect(try Data(contentsOf: folder.appendingPathComponent("liste-bozuk.json")) == Data(broken.utf8) || broken.isEmpty)
        // It goes on as before: a new capture comes first, and the leftovers are gone.
        recents.keep(Capture(kind: .image, cached: try file("yeni gelen.png")))
        #expect(recents.list().map { $0.file?.lastPathComponent } == ["yeni gelen.png", second.lastPathComponent, first.lastPathComponent])
        recents.sweep()
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left.filter { $0.hasPrefix("yeni-") || $0.hasPrefix("cizim-") || $0.hasPrefix("kucuk-") }.isEmpty && left.contains(first.lastPathComponent))
    }

    /// A list that can neither be read nor moved: nothing is deleted.
    @Test func withoutAListNothingIsSwept() throws {
        let recents = RecentCaptures(folder: folder), kept = try file("Kesit 2026-12-24 10.00.00.png")
        recents.sweep()
        #expect(FileManager.default.fileExists(atPath: kept.path))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("liste.json"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        recents.sweep()
        #expect(recents.list().compactMap(\.file?.lastPathComponent) == [kept.lastPathComponent])
        #expect(FileManager.default.fileExists(atPath: kept.path))
    }

    @Test func neverOverwrites() throws {
        #expect(FileNaming.freeURL(in: folder, name: "Kesit", ext: "png").lastPathComponent == "Kesit.png")
        _ = try file("Kesit.png")
        _ = try file("Kesit (2).png")
        #expect(FileNaming.freeURL(in: folder, name: "Kesit", ext: "png").lastPathComponent == "Kesit (3).png")
    }

    @Test func pngKeepsPixelsAndDensity() throws {
        let image = Fixture.image(width: 64, height: 32) { x, y in (UInt8(x * 3), UInt8(y * 5), 200) }
        let url = folder.appendingPathComponent("a.png")
        #expect(PNG.write(image, scale: 2, to: url))
        let read = try #require(PNG.read(url))
        #expect(read.scale == 2)
        #expect(Fixture.pixels(read.image) == Fixture.pixels(image))
        #expect(try #require(PNG.thumbnail(url, side: 16)).width == 16)
        #expect(try #require(PNG.thumbnail(image, side: 16)).height == 8)
        // A small capture isn't blown up.
        #expect(try #require(PNG.thumbnail(image, side: 500)).width == 64)
    }

    @Test func pngKeepsTheDisplaysColors() throws {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let image = Fixture.image(width: 8, height: 8, space: p3) { _, _ in (255, 0, 0) }
        let url = folder.appendingPathComponent("p3.png")
        let part = try #require(Bitmap.crop(image, to: CGRect(x: 0, y: 0, width: 4, height: 4)))
        #expect(PNG.write(part, scale: 1, to: url))
        let read = try #require(PNG.read(url))
        #expect(read.image.colorSpace?.isWideGamutRGB == true)
        #expect(Fixture.pixels(read.image)[0] == [255, 0, 0, 255])
    }

    @Test func finishedFilesMoveIntoPlace() throws {
        let place = folder.appendingPathComponent("yer.png")
        try FileMove.put(try file("ilk.png"), at: place)
        let second = folder.appendingPathComponent("ikinci.png")
        try Data("yeni".utf8).write(to: second)
        try FileMove.put(second, at: place)
        #expect(try Data(contentsOf: place) == Data("yeni".utf8))
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(!PNG.write(Fixture.image(width: 2, height: 2) { _, _ in (0, 0, 0) }, scale: 1, to: folder.appendingPathComponent("yok/a.png")))
    }

    /// ⌘S over a saved capture, with the person's folder on an external disk: here a small disk image Finder doesn't show.
    @Test func finishedFilesReplaceOnesOnAnotherDisk() throws {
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
        let image = folder.appendingPathComponent("disk.dmg").path, disk = folder.appendingPathComponent("disk", isDirectory: true)
        try #require(try hdiutil("create", "-size", "10m", "-fs", "HFS+", "-volname", "KesitSinama", image) == 0)
        try #require(try hdiutil("attach", "-nobrowse", "-mountpoint", disk.path, image) == 0)
        defer { _ = try? hdiutil("detach", "-force", disk.path) }
        let place = disk.appendingPathComponent("yer.png")
        try Data("eski".utf8).write(to: place)
        let drawn = folder.appendingPathComponent("cizim.png")
        try Data("yeni".utf8).write(to: drawn)
        try FileMove.put(drawn, at: place)
        #expect(try Data(contentsOf: place) == Data("yeni".utf8))
        #expect(!FileManager.default.fileExists(atPath: drawn.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: disk.path).filter { !$0.hasPrefix(".") } == ["yer.png"])
    }

    @Test func aFailedMoveLosesNothing() throws {
        let locked = folder.appendingPathComponent("kilitli", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let place = locked.appendingPathComponent("yer.png")
        try Data("eski".utf8).write(to: place)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        let drawn = try file("cizim.png")
        #expect(throws: (any Error).self) { try FileMove.put(drawn, at: place) }
        #expect(throws: (any Error).self) { try FileMove.put(drawn, at: locked.appendingPathComponent("yok.png")) }
        #expect(try Data(contentsOf: place) == Data("eski".utf8))
        #expect(try Data(contentsOf: drawn) == Data("x".utf8))
    }

    /// "Copied" is said only of what is on the clipboard: a failed save was once announced as a copy.
    @Test func whatIsSaidIsWhatHappened() {
        #expect(CaptureResult(isSaved: true, isCopied: true) == .savedAndCopied)
        #expect(CaptureResult(isSaved: true, isCopied: false) == .saved)
        #expect(CaptureResult(isSaved: false, isCopied: true) == .copied)
        #expect(CaptureResult(isSaved: false, isCopied: false) == .kept)
    }

    @Test func pngInMemoryIsTheSamePicture() throws {
        let image = Fixture.image(width: 40, height: 20) { x, y in (UInt8(x * 5), UInt8(y * 9), 90) }
        let url = folder.appendingPathComponent("bellekten.png")
        try #require(PNG.data(image, scale: 2)).write(to: url)
        let read = try #require(PNG.read(url))
        #expect(read.scale == 2 && Fixture.pixels(read.image) == Fixture.pixels(image))
    }

    @Test func keepsTheLastFive() throws {
        let recents = RecentCaptures(folder: folder)
        var files: [URL] = []
        for number in 1...7 {
            let url = try file("\(number).png")
            files.append(url)
            let capture = Capture(kind: .image, cached: url)
            try Data("k".utf8).write(to: recents.smallPicture(of: capture))
            recents.keep(capture)
        }
        let small = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("kucuk-") }
        #expect(small.count == 5)
        #expect(recents.list().compactMap(\.file?.lastPathComponent) == ["7.png", "6.png", "5.png", "4.png", "3.png"])
        #expect(!FileManager.default.fileExists(atPath: files[0].path))
        #expect(FileManager.default.fileExists(atPath: files[2].path))
    }

    /// The folder's address may or may not end in a slash; old copies go either way.
    @Test func cleansAFolderNamedWithoutASlash() throws {
        let recents = RecentCaptures(folder: URL(fileURLWithPath: folder.path, isDirectory: false), limit: 1)
        let old = try file("old.png")
        recents.keep(Capture(kind: .image, cached: old))
        recents.keep(Capture(kind: .image, cached: try file("new.png")))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func neverDeletesThePersonsFiles() throws {
        let mine = folder.appendingPathComponent("mine", isDirectory: true)
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        let saved = mine.appendingPathComponent("saved.png")
        try Data("x".utf8).write(to: saved)
        let recents = RecentCaptures(folder: folder, limit: 1)
        recents.keep(Capture(kind: .image, saved: saved))
        // Even listed as a cached file, one outside the cache folder is left alone.
        recents.keep(Capture(kind: .image, cached: saved))
        recents.keep(Capture(kind: .image, cached: try file("next.png")))
        #expect(FileManager.default.fileExists(atPath: saved.path))
    }

    @Test func drawingOnACaptureReplacesTheOldCopy() throws {
        let recents = RecentCaptures(folder: folder)
        let old = try file("old.png")
        var capture = Capture(kind: .image, cached: old)
        recents.keep(capture)
        recents.keep(Capture(kind: .image, cached: try file("other.png")))
        capture.cached = try file("drawn.png")
        recents.keep(capture)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(recents.list().compactMap(\.file?.lastPathComponent) == ["other.png", "drawn.png"])
    }

    @Test func missingFilesLeaveTheList() throws {
        let recents = RecentCaptures(folder: folder)
        let url = try file("gone.png")
        recents.keep(Capture(kind: .image, cached: url))
        try FileManager.default.removeItem(at: url)
        #expect(recents.list().isEmpty)
    }

    @Test func shortcuts() {
        let area = Shortcut(keyCode: 23, modifiers: Shortcut.option | Shortcut.command)
        #expect(area.display() == "⌥⌘5" && area.isValid)
        #expect(!Shortcut(keyCode: 23, modifiers: Shortcut.shift).isValid)
        #expect(Shortcut(keyCode: 96, modifiers: 0).isValid)
        // The Turkish layout prints ı where the ANSI one prints I.
        #expect(Shortcut(keyCode: 34, modifiers: Shortcut.command).display(keyName: "I") == "⌘I")
        // In words, for VoiceOver: no key is left as a sign.
        #expect(area.spoken() == "Option Command 5" && Shortcut(keyCode: 34, modifiers: Shortcut.control | Shortcut.shift).spoken(keyName: "I") == "Control Shift I")
        for code in Array(Shortcut.fixedNames.keys) + Array(Shortcut.ansiNames.keys) { #expect(Shortcut(keyCode: code, modifiers: 0).spoken().allSatisfy { $0.isLetter || $0.isNumber || $0 == " " }, "\(code)") }
    }

    /// F5 worked as a shortcut but the menu showed nothing beside its item.
    @Test func everyKeyWithAFixedNameHasOneForTheMenu() {
        #expect(Set(Shortcut.menuKeys.keys) == Set(Shortcut.fixedNames.keys))
        #expect(Set(Shortcut.menuKeys.values).count == Shortcut.menuKeys.count)
        #expect(Shortcut(keyCode: 96, modifiers: 0).menuKey == "\u{F708}")
        #expect(Shortcut(keyCode: 23, modifiers: Shortcut.command).menuKey == nil)
    }
}
