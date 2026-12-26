import AppKit
@preconcurrency import AVFoundation
import Observation

/// What the editor shows and changes. One film, one window, one process.
@MainActor
@Observable
final class FilmModel {
    /// Where the film is now: Finder may rename or move it while it is open here.
    var project: FilmProject { place.now.map(FilmProject.init) ?? opened }
    @ObservationIgnored private let opened: FilmProject
    @ObservationIgnored private let place: FolderPlace
    let track: PointerTrack
    let duration: Double
    let pictureSize: CGSize
    let scale: Double
    let hasSound: Bool
    @ObservationIgnored let player: AVPlayer
    @ObservationIgnored let output: AVPlayerItemVideoOutput

    private(set) var edit: FilmEdit
    var selected: Zoom.ID? { didSet { if selected != oldValue { needsDrawing = true } } }
    /// The part of the timeline the arrow keys move (TimelineParts.swift), and whether it is marked: only once a key chose it.
    var chosen = TimelinePart.playhead
    var showsChosen = false
    /// No film is cut shorter than this.
    static let shortestFilm = 0.5
    /// Where the film is, in seconds of the recording.
    private(set) var time = 0.0
    private(set) var isPlaying = false
    private(set) var strip: [CGImage] = []
    /// While the place of a zoom is chosen the whole picture is shown.
    var isPlacing = false { didSet { needsDrawing = true } }
    @ObservationIgnored var needsDrawing = true

    enum Saving { case none, running(Double), done(URL), failed(String) }
    private(set) var saving = Saving.none
    @ObservationIgnored private var exporter: FilmExporter?

    @ObservationIgnored private var undone: [FilmEdit] = []
    @ObservationIgnored private var done: [FilmEdit] = []
    @ObservationIgnored private var lastChange: (what: String, when: ContinuousClock.Instant)?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    private static let lastLook = "sonGorunum"

    /// The look of the last film is kept here for the next one. The tests have a place of their own for each.
    @ObservationIgnored private let defaults: UserDefaults

    init(project: FilmProject, defaults: UserDefaults = .standard) async throws {
        self.defaults = defaults
        let asset = AVURLAsset(url: project.video)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw FilmExporter.Trouble.noVideo }
        duration = try await asset.load(.duration).seconds
        pictureSize = try await video.load(.naturalSize)
        hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        guard duration > 0.1, pictureSize.width > 0 else { throw FilmExporter.Trouble.noVideo }
        (opened, place) = (project, FolderPlace(project.folder))
        track = project.track()
        scale = project.info().scale
        let last = defaults.data(forKey: Self.lastLook).flatMap { try? JSONDecoder().decode(FilmEdit.self, from: $0) }
        let edit = project.edit() ?? project.firstEdit(duration: duration, like: last)
        self.edit = edit
        // A film opened again, or one that takes over the last film's look, has a size already.
        presetID = FilmPreset.all.first { $0.format == edit.format }?.id ?? ""
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
        ])
        let item = AVPlayerItem(asset: asset)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        seek(to: edit.kept(of: duration).lowerBound)
        Task { await self.readStrip(asset) }
    }

    var kept: ClosedRange<Double> { edit.kept(of: duration) }
    var length: Double { kept.upperBound - kept.lowerBound }
    var preset: FilmPreset? { FilmPreset.all.first { $0.id == presetID } }
    var presetID: String
    var selectedZoom: Zoom? { edit.zooms.first { $0.id == selected } }
    var previewWarning: String? {
        guard preset?.isPreview == true, !FilmPreset.previewLength.contains((length * 10).rounded() / 10) else { return nil }
        return T.previewLength(length)
    }

    // MARK: Changing

    /// Between the button going down and coming up again: one step back, however long the hand rests on the way, and never
    /// joined to the drag before it. The sliders don't say when they are let go; for them a pause ends the step.
    @ObservationIgnored private var isDragging = false

    func beginDrag() { (isDragging, lastChange) = (true, nil) }
    func endDrag() { (isDragging, lastChange) = (false, nil) }

    /// `what` names the kind of change: dragging one slider is one step back, however many values it went through.
    func change(_ what: String, _ change: (inout FilmEdit) -> Void) {
        var next = edit
        change(&next)
        guard next != edit else { return }
        let now = ContinuousClock.now
        if lastChange.map({ $0.what != what || !isDragging && $0.when.duration(to: now) > .seconds(1.2) }) ?? true { undone.append(edit) }
        lastChange = (what, now)
        done = []
        apply(next)
    }

    private func apply(_ next: FilmEdit) {
        edit = next
        presetID = FilmPreset.all.first { $0.format == next.format && $0.id == presetID }?.id ?? FilmPreset.all.first { $0.format == next.format }?.id ?? ""
        if case .done = saving { saving = .none }
        if case .failed = saving { saving = .none }
        if let selected, !next.zooms.contains(where: { $0.id == selected }) { self.selected = nil }
        if let id = chosen.zoomID, !next.zooms.contains(where: { $0.id == id }) { chosen = .playhead }
        needsDrawing = true
        hasUnsaved = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { save() }
        }
    }

    /// Something the person changed is not on the disk.
    @ObservationIgnored private(set) var hasUnsaved = false

    func save() {
        if (try? project.save(edit)) != nil { hasUnsaved = false }
        if let data = try? JSONEncoder().encode(edit) { defaults.set(data, forKey: Self.lastLook) }
    }

    func undo() { step(&undone, &done) }
    func redo() { step(&done, &undone) }
    private func step(_ from: inout [FilmEdit], _ to: inout [FilmEdit]) {
        guard let next = from.popLast() else { return NSSound.beep() }
        to.append(edit)
        lastChange = nil
        apply(next)
    }

    func choose(_ preset: FilmPreset) {
        presetID = preset.id
        change("boyut") { $0.format = preset.format }
    }

    func addZoom(at time: Double) {
        guard let space = edit.zooms.space(at: time, duration: duration) else { return NSSound.beep() }
        let zoom = Zoom(start: space.lowerBound, end: space.upperBound)
        change("ekle \(zoom.id)") { edit in
            edit.zooms.append(zoom)
            edit.zooms.sort { $0.start < $1.start }
        }
        selected = zoom.id
    }

    func deleteSelected() {
        guard let selected else { return NSSound.beep() }
        change("sil \(selected)") { $0.zooms.removeAll { $0.id == selected } }
    }

    func resetZooms() { change("yeniden") { $0.zooms = AutoZoom.zooms(for: track.clicks, duration: duration) } }

    func setBackdrop(picture: URL) {
        do {
            let backdrop = try project.adopt(picture)
            change("resim") { $0.backdrop = backdrop }
        } catch { NSSound.beep() }
    }

    // MARK: Playing

    func togglePlay() {
        if isPlaying { return pause() }
        if time >= kept.upperBound - 0.05 || time < kept.lowerBound { seek(to: kept.lowerBound) }
        isPlaying = true
        player.play()
    }

    func pause() {
        isPlaying = false
        player.pause()
    }

    func seek(to time: Double) {
        self.time = max(0, min(duration, time))
        needsDrawing = true
        player.seek(to: CMTime(seconds: self.time, preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Called for every picture of the display while the film plays.
    func follow() {
        guard isPlaying else { return }
        time = player.currentTime().seconds
        if time >= kept.upperBound {
            pause()
            seek(to: kept.upperBound)
        } else if player.timeControlStatus == .paused { isPlaying = false }
    }

    private func readStrip(_ asset: AVAsset) async {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 240, height: 240)
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.positiveInfinity, .positiveInfinity)
        var pictures: [CGImage] = []
        for index in 0..<14 {
            if let image = try? await generator.image(at: CMTime(seconds: duration * (Double(index) + 0.5) / 14, preferredTimescale: 600)).image { pictures.append(image) }
        }
        strip = pictures
    }

    // MARK: Saving the film

    func export() {
        if case .running = saving { return }
        pause()
        save()
        let project = project, folder = project.folder.deletingLastPathComponent(), name = project.folder.deletingPathExtension().lastPathComponent
        var target = folder.appendingPathComponent(name + ".mp4"), number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(name) (\(number)).mp4")
            number += 1
        }
        let exporter = FilmExporter(project: project, edit: edit, needsSound: preset?.isPreview == true)
        self.exporter = exporter
        saving = .running(0)
        exportTask = Task {
            defer { self.exporter = nil }
            do {
                _ = try await exporter.export(to: target) { part in Task { @MainActor in if case .running = self.saving { self.saving = .running(part) } } }
                saving = .done(target)
            } catch FilmExporter.Trouble.stopped { saving = .none } catch {
                saving = .failed(error.localizedDescription)
                return error.localizedDescription
            }
            return nil
        }
    }

    /// Ends with the export; why it failed, if it did.
    @ObservationIgnored private(set) var exportTask: Task<String?, Never>?

    func stopExport() { exporter?.stop() }
    var isExporting: Bool { exporter != nil }
    var name: String { project.folder.deletingPathExtension().lastPathComponent }
}

/// Follows a folder through renames and moves on its disk.
final class FolderPlace: Sendable {
    private let descriptor: Int32

    /// Opened only to be asked where it is: the disk can still be ejected.
    init(_ folder: URL) { descriptor = open(folder.path, O_EVTONLY) }
    deinit { if descriptor >= 0 { close(descriptor) } }

    /// Nil when it is gone.
    var now: URL? {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard descriptor >= 0, fcntl(descriptor, F_GETPATH, &path) == 0 else { return nil }
        let url = URL(fileURLWithPath: String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self), isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Films that are still being written although the window shows another one, or none any more. The program doesn't end
/// before they have, and a failure is told also when nobody watches.
@MainActor
final class FilmExports {
    private(set) var left: [FilmModel] = []
    var isEmpty: Bool { left.isEmpty }
    /// The film's name and what went wrong. It may show an alert and wait for the answer.
    var onFailure: (String, String) -> Void = { _, _ in }

    /// The window lets go of this film.
    func leave(_ model: FilmModel) {
        guard model.isExporting, !left.contains(where: { $0 === model }) else { return }
        left.append(model)
        Task {
            if let why = await model.exportTask?.value { onFailure(model.name, why) }
            left.removeAll { $0 === model }
        }
    }
}
