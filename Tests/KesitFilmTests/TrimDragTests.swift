import AppKit
import Testing
@testable import KesitFilm

/// The yellow ends of the recording, dragged with the pointer.
@MainActor
@Suite(.serialized) struct TrimDragTests {
    private final class NoDefaults: UserDefaults {
        override func data(forKey name: String) -> Data? { nil }
        override func set(_ value: Any?, forKey name: String) {}
    }

    private func drag(_ view: TimelineView, from: CGFloat, to: CGFloat, y: CGFloat = 43) throws {
        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, from))
        for step in 0...30 { view.mouseDragged(with: try event(.leftMouseDragged, from + (to - from) * CGFloat(step) / 30)) }
        view.mouseUp(with: try event(.leftMouseUp, to))
    }

    /// Wherever the playhead stands, also right under the handle, and whatever was changed before.
    @Test func theEndIsTakenWhereverThePlayheadStands() async throws {
        let project = FilmProject(folder: FileManager.default.temporaryDirectory.appendingPathComponent("KesitKirpma-\(UUID().uuidString).kesitfilm", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: project.folder) }
        _ = try await MadeUp.record(project, seconds: 8, size: CGSize(width: 160, height: 100), scale: 1)
        for place in [0.0, 4, 7.9, 8] {
            let model = try await FilmModel(project: project, defaults: NoDefaults()), view = TimelineView(model: model)
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 867, height: TimelineView.height), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = view
            model.seek(to: place)
            let room: CGFloat = 867 - 36
            try drag(view, from: 18 + room - 4, to: 18 + room - 4 - room / model.duration)
            #expect(model.edit.trimEnd.map { model.duration - $0 > 0.9 && model.duration - $0 < 1.2 } == true, "\(place): \(String(describing: model.edit.trimEnd))")
            model.undo()
            #expect(model.edit.trimEnd == nil)
        }
    }
}
