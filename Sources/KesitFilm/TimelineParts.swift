import AppKit
import KesitWords

/// What can be taken hold of on the timeline. The pointer finds it by its place, the keys go from one to the next, and
/// VoiceOver reads each as a slider: all three move it through `FilmModel.move`.
enum TimelinePart: Hashable {
    case playhead, trimStart, trimEnd
    case zoom(Zoom.ID), zoomStart(Zoom.ID), zoomEnd(Zoom.ID)

    var zoomID: Zoom.ID? {
        switch self {
        case let .zoom(id), let .zoomStart(id), let .zoomEnd(id): id
        case .playhead, .trimStart, .trimEnd: nil
        }
    }
}

extension FilmModel {
    /// From left to right, each zoom followed by its two ends.
    var parts: [TimelinePart] { [.playhead, .trimStart] + edit.zooms.flatMap { [.zoom($0.id), .zoomStart($0.id), .zoomEnd($0.id)] } + [.trimEnd] }

    private func zoom(_ part: TimelinePart) -> Zoom? { part.zoomID.flatMap { id in edit.zooms.first { $0.id == id } } }

    /// Where it is, in seconds of the recording, as the ruler counts.
    func moment(of part: TimelinePart) -> Double {
        switch part {
        case .playhead: time
        case .trimStart: kept.lowerBound
        case .trimEnd: kept.upperBound
        case .zoom, .zoomStart: zoom(part)?.start ?? 0
        case .zoomEnd: zoom(part)?.end ?? 0
        }
    }

    /// How far it could go if no neighbor were in its way.
    func reach(of part: TimelinePart) -> ClosedRange<Double> {
        func range(_ low: Double, _ high: Double) -> ClosedRange<Double> { low...max(low, high) }
        guard let zoom = zoom(part) else {
            return switch part {
            case .trimStart: range(0, kept.upperBound - Self.shortestFilm)
            case .trimEnd: range(min(duration, kept.lowerBound + Self.shortestFilm), duration)
            default: range(0, duration)
            }
        }
        return switch part {
        case .zoomStart: range(0, zoom.end - Zoom.shortest)
        case .zoomEnd: range(min(duration, zoom.start + Zoom.shortest), duration)
        default: range(0, duration - (zoom.end - zoom.start))
        }
    }

    func name(of part: TimelinePart) -> String {
        let number = (edit.zooms.firstIndex { $0.id == part.zoomID } ?? 0) + 1
        return switch part {
        case .playhead: T.playhead
        case .trimStart: T.filmStart
        case .trimEnd: T.filmEnd
        case .zoom: T.zoomName(number)
        case .zoomStart: T.zoomStart(number)
        case .zoomEnd: T.zoomEnd(number)
        }
    }

    /// Its place in words, for whoever listens.
    func spoken(_ part: TimelinePart) -> String {
        guard case .zoom = part, let zoom = zoom(part) else { return T.spoken(moment(of: part)) }
        return T.zoomPlace(Words.decimal(zoom.scale), T.spoken(zoom.start), T.spoken(zoom.end))
    }

    // MARK: Moving

    func trim(start: Double) {
        change("bas") { $0.trimStart = max(0, min(start, $0.kept(of: duration).upperBound - Self.shortestFilm)) }
        seek(to: kept.lowerBound)
    }

    func trim(end: Double) {
        change("son") { edit in
            let end = min(duration, max(end, edit.trimStart + Self.shortestFilm))
            edit.trimEnd = duration - end < 0.02 ? nil : end
        }
        seek(to: kept.upperBound)
    }

    /// Puts it at a moment, or as near as its neighbors let it, and shows the picture there.
    func move(_ part: TimelinePart, to moment: Double) {
        pause()
        switch part {
        case .playhead: seek(to: moment)
        case .trimStart: trim(start: moment)
        case .trimEnd: trim(end: moment)
        case let .zoom(id):
            guard let zoom = zoom(part) else { return }
            change("tasi \(id)") { $0.zooms.place(id, start: moment, end: moment + zoom.end - zoom.start, duration: duration) }
            showSelected()
        case let .zoomStart(id):
            guard let zoom = zoom(part) else { return }
            change("uc \(id)") { $0.zooms.place(id, start: moment, end: zoom.end, duration: duration) }
            seek(to: self.moment(of: part))
        case let .zoomEnd(id):
            guard let zoom = zoom(part) else { return }
            change("uc \(id)") { $0.zooms.place(id, start: zoom.start, end: moment, duration: duration) }
            seek(to: self.moment(of: part))
        }
    }

    /// One step: a picture for the playhead and a tenth of a second for the rest, or a whole second.
    func nudge(_ part: TimelinePart, forward: Bool, far: Bool = false) {
        let step = far ? 1 : part == .playhead ? 1 / 60 : 0.1
        move(part, to: moment(of: part) + (forward ? step : -step))
    }

    // MARK: Choosing

    /// Its zoom is chosen with it, so that ⌫ and the sidebar mean the same one.
    func choose(_ part: TimelinePart) {
        chosen = part
        selected = part.zoomID
        guard part.zoomID != nil else { return }
        pause()
        showSelected()
    }

    /// The next one along the timeline, and from the last to the first. A zoom chosen with the pointer is where it begins.
    func chooseNext(forward: Bool) {
        showsChosen = true
        if chosen == .playhead, let selected { return choose(.zoom(selected)) }
        let all = parts, now = all.firstIndex(of: chosen) ?? 0
        choose(all[(now + (forward ? 1 : all.count - 1)) % all.count])
    }

    /// To where the chosen zoom has arrived, so it can be seen.
    func showSelected() {
        guard let zoom = selectedZoom, time < zoom.start || time > zoom.end else { return }
        seek(to: min(zoom.end, zoom.start + 1))
    }

    /// Moves the place the chosen zoom looks at, in parts of the picture. One that followed the pointer stays there from then on.
    func look(byX x: Double, y: Double) {
        guard let zoom = selectedZoom else { return }
        let now = track.position(at: (zoom.start + zoom.end) / 2) ?? CGPoint(x: 0.5, y: 0.5)
        pause()
        showSelected()
        change("yer \(zoom.id)") { edit in
            guard let index = edit.zooms.firstIndex(where: { $0.id == zoom.id }) else { return }
            (edit.zooms[index].x, edit.zooms[index].y) = (max(0, min(1, (zoom.x ?? now.x) + x)), max(0, min(1, (zoom.y ?? now.y) + y)))
        }
    }
}

/// The editor's keys: space plays, ⌫ deletes the chosen zoom, ↑ and ↓ choose a part of the timeline, ← and → move it, and with
/// nothing chosen they step one picture. ⇧ goes farther, ⌥ moves the place the zoom looks at, ⎋ lets go.
@MainActor
enum EditorKeys {
    static func press(_ event: NSEvent, in model: FilmModel) -> Bool {
        let held = event.modifierFlags.intersection([.command, .control, .option, .shift]), far = held.contains(.shift)
        guard held.isDisjoint(with: [.command, .control]) else { return false }
        if held.contains(.option) {
            guard model.selectedZoom != nil else { return false }
            let step = far ? 0.1 : 0.02
            switch event.keyCode {
            case 123: model.look(byX: -step, y: 0)
            case 124: model.look(byX: step, y: 0)
            case 125: model.look(byX: 0, y: step)
            case 126: model.look(byX: 0, y: -step)
            default: return false
            }
            return true
        }
        switch event.keyCode {
        case 49: model.togglePlay()
        case 51, 117: model.deleteSelected()
        case 53:
            guard model.selected != nil || model.showsChosen else { return false }
            model.choose(.playhead)
            model.showsChosen = false
        case 123: model.nudge(model.chosen, forward: false, far: far)
        case 124: model.nudge(model.chosen, forward: true, far: far)
        case 125: model.chooseNext(forward: true)
        case 126: model.chooseNext(forward: false)
        default: return false
        }
        return true
    }

    /// Whether a key is the editor's. Not while something is typed, and not while a control has been chosen for the keys: with
    /// macOS's keyboard navigation on, Tab goes through the buttons and sliders, and there space presses the button and the
    /// arrows move the slider.
    static func areOurs(in window: NSWindow, navigates: Bool) -> Bool {
        guard let responder = window.firstResponder else { return true }
        if responder is NSText { return false }
        return !navigates || responder === window || responder is TimelineView || responder is FilmPreviewView
    }
}
