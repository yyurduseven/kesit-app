import AppKit
import CoreVideo
import Foundation
import Metal
import Testing
@testable import KesitFilm

/// Writes real films from a made-up recording whose pictures carry their numbers, and reads the numbers back.
@Suite(.serialized) struct ExportTests {
    private static let size = CGSize(width: 960, height: 600)

    private func made(_ seconds: Double) async throws -> FilmProject {
        let project = FilmProject(folder: FileManager.default.temporaryDirectory.appendingPathComponent("kesit-\(UUID().uuidString).\(FilmProject.ext)"))
        _ = try await MadeUp.record(project, seconds: seconds, size: Self.size, scale: 1)
        return project
    }

    /// Where the number's squares lie in each picture of the film.
    private func places(_ edit: FilmEdit, _ project: FilmProject, duration: Double) -> (Int, CGSize) -> [CGPoint] {
        let plan = FilmPlan(edit: edit, track: project.track(), picture: Self.size, scale: 1, duration: duration), first = edit.kept(of: duration).lowerBound
        return { index, _ in
            let frame = plan.frame(at: first + Double(index) / Double(edit.format.rate))
            return (0..<MadeUp.bits).map { bit in
                let square = MadeUp.square(bit, in: Self.size)
                return CGPoint(x: frame.minX + square.midX / Self.size.width * frame.width, y: frame.minY + (1 - square.midY / Self.size.height) * frame.height)
            }
        }
    }

    @Test func everyRecordedPictureIsInTheFilmOnceAndInOrder() async throws {
        let project = try await made(3), file = project.folder.appendingPathComponent("film.mp4")
        var edit = FilmEdit()
        edit.hidesPointer = true
        edit.format = FilmFormat(width: 1280, height: 720)
        let report = try await FilmExporter(project: project, edit: edit).export(to: file)
        let count = try await FilmCount.count(file, places: places(edit, project, duration: 3))
        #expect(report.frames == 180 && count.frames == 180 && abs(count.length - 3) < 0.001)
        #expect(count.numbers == Array(0..<180), "\(count.numbers)")
        #expect(count.alike == 0 && count.longest < 0.0168 && count.shortest > 0.0166, "\(count)")
        #expect(!count.hasSound)
        // Nothing but the film is left behind, hidden or not.
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: project.folder.path)) == ["kayit.mov", "imlec.json", "bilgi.json", "film.mp4"])
    }

    @Test func aCutFilmBeginsAndEndsWhereItWasCut() async throws {
        let project = try await made(3), file = project.folder.appendingPathComponent("film.mp4")
        var edit = FilmEdit()
        edit.hidesPointer = true
        // Thirty a second takes every second one; a preview for the App Store gets a sound track.
        edit.format = FilmFormat(width: 1280, height: 720, rate: 30)
        (edit.trimStart, edit.trimEnd) = (1, 2.5)
        _ = try await FilmExporter(project: project, edit: edit, needsSound: true).export(to: file)
        let count = try await FilmCount.count(file, places: places(edit, project, duration: 3))
        #expect(count.numbers == Array(stride(from: 60, to: 150, by: 2)), "\(count.numbers)")
        #expect(count.hasSound && abs(count.length - 1.5) < 0.05, "\(count)")
    }

    @Test func colorsStayAsTheyAre() async throws {
        let project = try await made(0.5), file = project.folder.appendingPathComponent("film.mp4")
        var edit = FilmEdit()
        (edit.hidesPointer, edit.shadow, edit.backdrop) = (true, 0, .color(FilmColor(0.2, 0.4, 0.8)))
        edit.format = FilmFormat(width: 1280, height: 720)
        _ = try await FilmExporter(project: project, edit: edit).export(to: file)
        let plan = FilmPlan(edit: edit, track: project.track(), picture: Self.size, scale: 1, duration: 0.5), frame = plan.frame(at: 0.25)
        // macOS rounds down each time it turns colors into the video's kind and back, which happens four times here.
        let seen = try await FilmCount.colors(file, at: [CGPoint(x: 20, y: 20), CGPoint(x: frame.minX + frame.width * 0.5, y: frame.minY + frame.height * 0.06), CGPoint(x: frame.minX + frame.width * 0.71, y: frame.minY + frame.height * 0.26)])
        for (color, wanted) in zip(seen, [SIMD3<Int>(51, 102, 204), SIMD3<Int>(251, 251, 251), SIMD3<Int>(41, 107, 240)]) {
            let off = color &- wanted
            #expect(max(abs(off.x), abs(off.y), abs(off.z)) <= 8, "\(color) yerine \(wanted) olmalı")
        }
    }

    @Test func givingUpLeavesNoFile() async throws {
        let project = try await made(2), file = project.folder.appendingPathComponent("film.mp4"), exporter = FilmExporter(project: project, edit: FilmEdit())
        exporter.stop()
        await #expect(throws: (any Error).self) { try await exporter.export(to: file) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: project.folder.path).filter { $0.hasSuffix(".mp4") }.isEmpty)
    }
}

/// The editor's model without a window.
@MainActor
@Suite struct ModelTests {
    /// A vertical App Store film opened again said "16:9" and was exported without the sound track Apple asks for.
    @Test func aFilmOpenedAgainKnowsItsSize() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KesitModel-\(UUID().uuidString).kesitfilm", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let project = FilmProject(folder: folder)
        _ = try await MadeUp.record(project, seconds: 1, size: CGSize(width: 320, height: 200), scale: 1)
        let iphone = try #require(FilmPreset.all.first { $0.isPreview && $0.format.height > $0.format.width })
        var edit = project.firstEdit(duration: 1, like: nil)
        edit.format = iphone.format
        try project.save(edit)
        let model = try await open(project)
        #expect(model.preset?.id == iphone.id)
        #expect(model.previewWarning == T.previewLength(1))
    }

    /// Remembers nothing, or each test would begin with the look another one left.
    private final class NoDefaults: UserDefaults {
        override func data(forKey name: String) -> Data? { nil }
        override func set(_ value: Any?, forKey name: String) {}
    }

    private func open(_ project: FilmProject) async throws -> FilmModel { try await FilmModel(project: project, defaults: NoDefaults()) }

    private func made(_ seconds: Double = 1) async throws -> FilmProject {
        let project = FilmProject(folder: FileManager.default.temporaryDirectory.appendingPathComponent("KesitModel-\(UUID().uuidString)/Film.kesitfilm", isDirectory: true))
        _ = try await MadeUp.record(project, seconds: seconds, size: CGSize(width: 320, height: 200), scale: 1)
        return project
    }

    /// The film's file takes the recording's name, so renaming it while it is open is natural. What was changed after that
    /// was lost without a word.
    @Test func changesFollowARenamedFilm() async throws {
        let project = try await made(), model = try await open(project)
        let parent = project.folder.deletingLastPathComponent(), renamed = parent.appendingPathComponent("Yeni Ad İ.kesitfilm", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.moveItem(at: project.folder, to: renamed)
        model.change("pay") { $0.margin = 0.123 }
        #expect(model.hasUnsaved)
        model.save()
        #expect(!model.hasUnsaved && FilmProject(folder: renamed).edit()?.margin == 0.123 && model.name == "Yeni Ad İ")
        #expect(!FileManager.default.fileExists(atPath: project.folder.path))
        // Gone altogether: it is known that nothing was saved.
        try FileManager.default.removeItem(at: renamed)
        model.change("pay") { $0.margin = 0.2 }
        model.save()
        #expect(model.hasUnsaved)
    }

    /// Holding still to look made two steps of one drag, and two quick drags became one.
    @Test func oneDragIsOneStepBack() async throws {
        let project = try await made(), model = try await open(project), before = model.edit
        defer { try? FileManager.default.removeItem(at: project.folder.deletingLastPathComponent()) }
        model.beginDrag()
        model.change("son") { $0.trimEnd = 0.9 }
        try await Task.sleep(for: .seconds(1.3))
        model.change("son") { $0.trimEnd = 0.8 }
        model.endDrag()
        let first = model.edit
        model.beginDrag()
        model.change("son") { $0.trimEnd = 0.7 }
        model.change("son") { $0.trimEnd = 0.6 }
        model.endDrag()
        model.undo()
        #expect(model.edit == first)
        model.undo()
        #expect(model.edit == before)
    }

    /// Another film was opened while one was being written, and closing the window ended the program in the middle of it.
    @Test func everyFilmIsFinishedBeforeTheProgramEnds() async throws {
        let one = try await made(), two = try await made(), locked = try await made(), exports = FilmExports()
        let folders = [one, two, locked].map { $0.folder.deletingLastPathComponent() }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders[2].path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folders[2].path)
            folders.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        var failed: [String] = []
        exports.onFailure = { name, why in failed.append("\(name) \(why.isEmpty)") }
        for project in [one, two, locked] {
            let model = try await open(project)
            exports.leave(model)
            #expect(exports.left.count < 3)
            model.export()
            exports.leave(model)
            exports.leave(model)
        }
        #expect(!exports.isEmpty)
        for _ in 0..<600 where !exports.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(exports.isEmpty && failed == ["Film false"])
        #expect(folders.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Film.mp4").path) } == [true, true, false])
    }

    /// With a zoom chosen the film shows the zoom. A click on it was read as if the whole picture were there.
    @Test(arguments: [false, true]) func aClickMeansWhatIsSeen(fills: Bool) async throws {
        let project = try await made(3), model = try await open(project)
        defer { try? FileManager.default.removeItem(at: project.folder.deletingLastPathComponent()) }
        // Close enough for the camera to reach that place in both shapes.
        let zoom = Zoom(start: 0, end: 3, scale: 3, x: 0.3, y: 0.4)
        model.change("ornek") { edit in
            edit.zooms = [zoom]
            edit.fills = fills
            if fills { edit.format = FilmFormat(width: 1080, height: 1920) }
        }
        model.selected = zoom.id
        model.seek(to: 2)
        let view = FilmPreviewView(model: model, renderer: try FilmRenderer())
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func pointer(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // The middle of the film shows the place the zoom looks at.
        view.mouseDown(with: try pointer(.leftMouseDown, 450, 350))
        let chosen = try #require(model.selectedZoom)
        #expect(abs(chosen.x! - 0.3) < 0.02 && abs(chosen.y! - 0.4) < 0.02, "\(chosen)")
        view.mouseDragged(with: try pointer(.leftMouseDragged, 470, 350))
        let moved = try #require(model.selectedZoom)
        #expect(moved.x! > chosen.x! + 0.005 && moved.x! < chosen.x! + 0.2 && abs(moved.y! - chosen.y!) < 0.001, "\(moved)")
        view.mouseUp(with: try pointer(.leftMouseUp, 470, 350))
        #expect(!model.isPlacing)
        window.contentView = nil
    }

    @Test func aRecordingThatNeverBeganLeavesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KesitBos-\(UUID().uuidString)", isDirectory: true), project = FilmProject(folder: folder.appendingPathComponent("a.kesitfilm", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: project.folder, withIntermediateDirectories: true)
        try project.save(FilmProject.Info(scale: 2))
        // With anything else in it, it stays.
        let other = project.folder.appendingPathComponent("not.txt")
        try Data("x".utf8).write(to: other)
        project.discardIfEmpty()
        #expect(FileManager.default.fileExists(atPath: other.path))
        try FileManager.default.removeItem(at: other)
        #expect(await !project.opens())
        project.discardIfEmpty()
        #expect(!FileManager.default.fileExists(atPath: project.folder.path) && FileManager.default.fileExists(atPath: folder.path))
        let whole = try await made()
        defer { try? FileManager.default.removeItem(at: whole.folder.deletingLastPathComponent()) }
        whole.discardIfEmpty()
        #expect(await whole.opens())
    }

    @Test func theClockNeverShowsTenTenths() {
        #expect(TimelineView.clock(1.9999999999999978, tenths: true) == "0:02,0")
        #expect(TimelineView.clock(61.25, tenths: true) == "1:01,2" && TimelineView.clock(59.96, tenths: false) == "0:59")
    }

    /// Without the pointer's file a zoom looks at the middle, not at the upper left corner.
    @Test func withoutAPointerTheMiddleIsShown() {
        let place = SmoothPointer(PointerTrack(), duration: 5, amount: 0.5).position(at: 2)
        #expect(place == CGPoint(x: 0.5, y: 0.5))
    }
}
