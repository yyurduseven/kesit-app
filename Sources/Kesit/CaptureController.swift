import AppKit
import KesitCore
import KesitVideo
import QuickLookThumbnailing
@preconcurrency import ScreenCaptureKit

/// The small pictures the preview and the menu show.
enum Thumbnails {
    static let side = 416

    /// The one made with the capture; without it, one made now.
    static func picture(of capture: Capture, in recents: RecentCaptures) async -> CGImage? {
        let small = recents.smallPicture(of: capture)
        if let picture = PNG.thumbnail(small, side: side) { return picture }
        guard let file = capture.file else { return nil }
        let picture: CGImage?
        switch capture.kind {
        case .image: picture = await Task.detached(priority: .userInitiated) { PNG.thumbnail(file, side: side) }.value
        // From macOS's own thumbnail service, which works in another process.
        case .video:
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: side, height: side), scale: 1, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
        if let picture { _ = PNG.write(picture, scale: 1, to: small) }
        return picture
    }
}

/// Takes a menu item or a shortcut from start to finish: choose, capture, copy or save, preview, draw.
@MainActor
final class CaptureController {
    let engine = CaptureEngine()
    let recorder = Recorder()
    let menu: StatusMenu
    /// The measuring run uses a pasteboard and folders of its own, never the person's.
    var pasteboard = NSPasteboard.general
    var recents = AppSettings.recents
    var folder: () -> URL = { AppSettings.folder }

    /// Called once for everything the person did that came to something, with the moment they did it. Only their own Kesit
    /// counts it (main.swift), never a check.
    var onUse: ((UsageLog.Action, Date) -> Void)?
    /// The person's own Kesit writes down what it is recording; the checks leave that mark alone.
    var marksRecordings = false

    /// The headless check shows nothing, and hears of trouble instead of an alert.
    var showsPreview = true
    var onFailure: ((String) -> Void)?

    private let preview = PreviewPanel()
    let notice = Notice()
    /// Captures that could not be saved. They stay where they are while the person may be dragging or drawing on one.
    private(set) lazy var waiting = WaitingSaves(recents: { [unowned self] in recents }, folder: { [unowned self] in folder() }) { [unowned self] in
        preview.frame != nil || editor != nil || prepared != nil
    }
    /// How much room there is where a recording goes. The checks have disks of their own.
    var diskSpace: @Sendable (URL) -> DiskSpace? = { DiskSpace(at: $0) }
    private var overlay: SelectionOverlay?
    private var editor: WindowProcess?
    /// What the drawing last said: how many marks, and whether it has the keyboard. Nil until it is on screen.
    private(set) var drawing: (marks: Int, hasKeyboard: Bool)?
    private var recordingFrame: RecordingFrame?
    private var isBusy = false
    /// How long the last shortcut was on its way, in milliseconds.
    private var key = 0.0

    init(menu: StatusMenu) {
        self.menu = menu
        recorder.onCutShort = { [weak self] video in
            guard let self else { return }
            finishing += 1
            Task {
                await self.recordingEnded(video, cutShort: true)
                self.finishing -= 1
            }
        }
    }

    /// From the menu: normally the app's own windows are left out of a capture. If macOS didn't list the app, the
    /// menu gets a moment to fade first.
    func runFromMenu(_ action: Action) {
        guard !engine.leavesOutOwnWindows else { return run(action) }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            run(action)
        }
    }

    /// `key`: milliseconds the shortcut was on its way.
    func run(_ action: Action, key: Double = 0) {
        let asked = ContinuousClock.now
        self.key = key
        if recorder.isRecording || film != nil, action.isVideo {
            stopRecording()
            return
        }
        // The same keys again put an open selection away.
        if let overlay {
            overlay.cancel()
            return
        }
        guard !isBusy, editor == nil else {
            NSSound.beep()
            return
        }
        // An alert of Kesit's still waits for its answer. A selection over it would hide it and take no clicks.
        guard NSApp.modalWindow == nil else {
            NSApp.activate()
            NSSound.beep()
            return
        }
        guard engine.isTesting || Permissions.requireScreenRecording() else { return }
        preview.dismiss()
        switch action {
        case .areaCopy: selectArea(L.hintCopy, asked: asked) { [weak self] in self?.take($0, copies: true, saves: false) }
        case .areaSave: selectArea(L.hintSave, asked: asked) { [weak self] in self?.take($0, copies: false, saves: true) }
        case .text:
            textReader?.giveUp()
            textReader = TextProcess.prepare(clipboard: pasteboard.name.rawValue)
            selectArea(L.hintText, asked: asked) { [weak self] in self?.takeText($0) }
        case .film:
            guard FilmProcess.app != nil else { return fail(L.filmFailed, nil) }
            selectArea(L.hintFilm, clickTakesAll: true, isEven: true, asked: asked) { [weak self] chosen in
                self?.isBusy = true
                Task {
                    let isRoom = await self?.hasRoom() == true
                    self?.isBusy = false
                    if isRoom { self?.recordFilm(chosen.screen, rect: chosen.rect) }
                }
            }
        case .videoArea: selectArea(L.hintVideo, isEven: true, asked: asked) { [weak self] in self?.record($0.screen, rect: $0.rect) }
        case .videoFull: if let screen = NSScreen.underPointer { record(screen, rect: nil) }
        case .fullScreen: takeFullScreen()
        case .window: selectWindow()
        }
    }

    // MARK: Choosing

    struct Selected {
        let screen: NSScreen
        let rect: CGRect
        let frozen: FrozenScreen
    }

    /// The screen under the pointer freezes first and by itself: with several at once, each waits for the others inside
    /// macOS, and the one the person looks at came after 200 ms or more. The rest follow side by side.
    private func selectArea(_ hint: String, clickTakesAll: Bool = false, isEven: Bool = false, asked: ContinuousClock.Instant, then: @escaping (Selected) -> Void) {
        let overlay = SelectionOverlay(mode: .area(hint: hint, clickTakesAll: clickTakesAll, isEven: isEven)) { [weak self] outcome in
            self?.overlay = nil
            if case let .area(screen, rect, frozen) = outcome { then(Selected(screen: screen, rect: rect, frozen: frozen)) }
            // Not taken by now: the choice was given up.
            self?.textReader?.giveUp()
            self?.textReader = nil
            self?.tellTrouble()
            Memory.releaseSoon()
        }
        self.overlay = overlay
        let first = NSScreen.underPointer, others = NSScreen.screens.filter { $0 != first }, key = key
        Task {
            var covered = 0, trouble: Error?
            @MainActor func cover(_ screen: NSScreen) async {
                guard overlay.isOpen else { return }
                do {
                    // The other screens wait for the pointer's; their steps are their own.
                    var timing = screen == first ? SelectionTiming(began: asked, key: key) : SelectionTiming()
                    let shot = try await engine.shoot(screen, timing: &timing)
                    overlay.cover(screen, frozen: shot) { timing.end($0) }
                    covered += 1
                    let took = asked.duration(to: .now)
                    Log.app.notice("Selection on display \(screen.displayID) after \(took.milliseconds, format: .fixed(precision: 0)) ms\(screen == first ? " (pointer)" : "", privacy: .public): \(timing.text, privacy: .public)")
                    onCovered?(screen, took, timing)
                } catch { trouble = error }
            }
            if let first { await cover(first) }
            let rest = others.map { screen in Task { @MainActor in await cover(screen) } }
            for task in rest { await task.value }
            if covered == 0, overlay.isOpen {
                overlay.cancel()
                fail(L.captureFailed, trouble)
            }
        }
    }

    /// Where the preview is, for the self-test.
    var previewFrame: CGRect? { preview.frame }

    /// For the measuring run.
    var onCovered: ((NSScreen, Duration, SelectionTiming) -> Void)?
    var currentOverlay: SelectionOverlay? { overlay }

    private func selectWindow() {
        let overlay = SelectionOverlay(mode: .window) { [weak self] outcome in
            guard let self else { return }
            self.overlay = nil
            tellTrouble()
            guard case let .window(window, screen) = outcome else { return }
            isBusy = true
            Task {
                defer { self.isBusy = false }
                do {
                    let shot = try await self.engine.shoot(window: window.id)
                    let result = AppSettings.fullScreenResult
                    await self.deliver(shot.picture, scale: shot.scale, copies: result.copies, saves: result.saves, screen: screen,
                                       origin: screen.local(window.frame).origin)
                } catch { self.fail(L.captureFailed, error) }
            }
        }
        self.overlay = overlay
        NSScreen.screens.forEach { overlay.cover($0, frozen: nil) }
    }

    // MARK: Pictures

    func take(_ selected: Selected, copies: Bool, saves: Bool) {
        guard let piece = piece(selected) else { return }
        Task { await deliver(piece.screen, piece.rect, scale: piece.scale, copies: copies, saves: saves, screen: selected.screen, origin: selected.rect.origin) }
    }

    private func takeFullScreen() {
        guard let screen = NSScreen.underPointer else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let picture = try await engine.shoot(screen), result = AppSettings.fullScreenResult
                await deliver(picture, scale: CGFloat(picture.width) / screen.frame.width, copies: result.copies, saves: result.saves, screen: screen, origin: nil)
            } catch { fail(L.captureFailed, error) }
        }
    }

    /// `earlier` is the capture that was drawn on, when this is its new version.
    func deliver(_ picture: FrozenScreen, _ rect: CGRect? = nil, scale: CGFloat, copies: Bool, saves: Bool, screen: NSScreen, origin: CGPoint?) async {
        let piece = PictureProcess.Piece(screen: picture, rect: rect ?? CGRect(x: 0, y: 0, width: picture.width, height: picture.height), scale: scale)
        let clipboard = copies ? pasteboard.name.rawValue : nil
        await deliver({ fresh, small in
            if await PictureProcess.write(piece, to: fresh, small: small, clipboard: clipboard) { return .init(isCopied: clipboard != nil) }
            // Should the helper fail, the picture still has to come out; then it costs this process some memory.
            Log.app.error("Picture process failed; writing here")
            guard let image = piece.screen.crop(piece.rect) else { return nil }
            guard PNG.write(image, scale: scale, to: fresh) else {
                // The disk is full. The clipboard needs none, and the pixels are here.
                return clipboard == nil ? nil : PNG.data(image, scale: scale).map { .init(png: $0) }
            }
            if let picture = PNG.thumbnail(image, side: Thumbnails.side) { _ = PNG.write(picture, scale: 1, to: small) }
            return .init()
        }, copies: copies, saves: saves, screen: screen, origin: origin)
    }

    private struct Made: Sendable {
        /// The clipboard already has it.
        var isCopied = false
        /// The picture itself, when it could not be written to a file.
        var png: Data?
    }

    /// The PNG is written once, off the main thread, and moved to where it belongs; the clipboard gets the same file's
    /// bytes. `make` writes it and its small picture.
    private func deliver(_ make: @escaping @Sendable (_ fresh: URL, _ small: URL) async -> Made?, copies: Bool, saves: Bool, screen: NSScreen, origin: CGPoint?, earlier: Capture? = nil) async {
        let folder = folder(), cache = recents.folder, aside = recents.waiting, name = FileNaming.name(for: Date(), prefix: AppSettings.filePrefix)
        // A saved capture that was drawn on keeps its file: the version with the marks takes its place.
        let target = saves ? earlier?.saved : nil
        var capture = earlier ?? Capture(kind: .image)
        let small = recents.smallPicture(of: capture)
        let written = await Task.detached(priority: .userInitiated) { () -> Written in
            var fresh = cache.appendingPathComponent("yeni-\(UUID().uuidString).png"), between: URL?
            defer { if let between { try? FileManager.default.removeItem(at: between) } }
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            var made = await make(fresh, small)
            if made == nil || made?.png != nil, saves {
                // The disk with the cache is full, but the person's folder may be on another one.
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                between = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
                if let there = between?.appendingPathComponent("yeni.png"), let again = await make(there, small), again.png == nil { (made, fresh) = (again, there) }
            }
            guard let made else { return Written(error: CocoaError(.fileWriteUnknown)) }
            if let png = made.png { return Written(png: png, error: CocoaError(.fileWriteUnknown)) }
            var written = Written(picture: PNG.thumbnail(small, side: Thumbnails.side) ?? PNG.thumbnail(fresh, side: Thumbnails.side), isCopied: made.isCopied)
            if saves {
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let place = target ?? FileNaming.freeURL(in: folder, name: name, ext: "png")
                    try FileMove.put(fresh, at: place)
                    written.file = place
                } catch { written.error = error }
            }
            // One that was to be saved waits for it, where nothing else is deleted.
            if saves, written.file == nil, let aside {
                try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
                let place = FileNaming.freeURL(in: aside, name: name, ext: "png")
                if (try? FileMove.put(fresh, at: place)) != nil { written.cached = place }
            }
            // A capture without a file stays in the cache.
            if written.file == nil, written.cached == nil {
                let place = FileNaming.freeURL(in: cache, name: name, ext: "png")
                if (try? FileMove.put(fresh, at: place)) != nil { written.cached = place }
            }
            return written
        }.value

        defer { Memory.releaseSoon() }
        var isCopied = written.isCopied
        if copies, !isCopied {
            if let png = written.png { isCopied = Clipboard.put(png, on: pasteboard) }
            else if let file = written.file ?? written.cached { isCopied = await Clipboard.copy(file, to: pasteboard) }
        }
        capture.cached = written.cached
        let waits = recents.waits(capture)
        // A drawing is a new version of a capture that was counted.
        if isCopied || written.file != nil || waits { onUse?(earlier == nil ? .capture : .annotate, Date()) }
        // Nothing new is on the disk: an earlier version of the capture stays as it is.
        guard let file = written.file ?? written.cached else { return fail(isCopied ? L.onlyCopied : L.saveFailed, written.error) }
        if let saved = written.file { capture.saved = saved }
        recents.keep(capture)
        let result = CaptureResult(isSaved: written.file != nil, isCopied: isCopied)
        // Said once, not with each capture; from then on the menu says how many wait.
        let note = waits && waiting.added() ? L.waitsNote : nil
        onDelivered?(result, note)
        showPreview(of: capture, file: file, picture: written.picture, title: waits ? (isCopied ? L.copiedAndWaits : L.waits) : L.title(result), note: note, screen: screen, origin: origin)
        if waits { Log.app.error("Waits to be saved: \(written.error.map { "\($0)" } ?? "", privacy: .public)") } else if let error = written.error { return fail(L.saveFailed, error) }
        if copies, !isCopied { fail(L.copyFailed, nil) }
    }

    /// For the headless check: what the preview would say.
    var onDelivered: ((CaptureResult, String?) -> Void)?

    /// The person asked for it in the menu, so they hear when it still can't be done.
    func saveWaiting() {
        preview.dismiss()
        Task {
            guard await waiting.tryNow() != nil else { return NSSound.beep() }
            if waiting.count > 0 { fail(L.stillWaits, nil, detail: L.stillWaitsDetail(folder().path)) }
        }
    }

    /// The capture as the list has it: one that waited may have been saved since the menu or the preview came up.
    private func newest(_ capture: Capture) -> Capture { recents.list().first { $0.id == capture.id } ?? capture }

    private struct Written: Sendable {
        var picture: CGImage?
        var png: Data?
        var isCopied = false
        var file: URL?
        var cached: URL?
        var error: (any Error)?
    }

    // MARK: Text

    /// Started with the selection, so it is ready when the area is chosen.
    private var textReader: HelperProcess.Running?

    private func takeText(_ selected: Selected) {
        guard let piece = piece(selected) else { return }
        let ready = textReader
        textReader = nil
        Task { await copyText(of: .piece(piece), screen: selected.screen, with: ready) }
    }

    private func piece(_ selected: Selected) -> PictureProcess.Piece? {
        let frozen = selected.frozen, size = selected.screen.frame.size
        let pixels = Geometry.pixelRect(selected.rect, viewSize: size, imageWidth: frozen.width, imageHeight: frozen.height)
        return pixels.isEmpty ? nil : .init(screen: frozen, rect: pixels, scale: CGFloat(frozen.width) / size.width)
    }

    /// Puts the text on the clipboard and says how much it was. The clipboard stays as it is if there is none.
    @discardableResult
    func copyText(of source: TextProcess.Source, screen: NSScreen, with ready: HelperProcess.Running? = nil) async -> TextProcess.Answer? {
        let asked = ContinuousClock.now, change = pasteboard.changeCount
        // Reading takes a second or so; without a word the person would wonder whether it began.
        if showsPreview { preview.show(.init(title: L.readingText, detail: L.readingTextDetail), on: screen, onClick: {}) }
        let shown = preview.count, answer = await TextProcess.read(source, clipboard: pasteboard.name.rawValue, change: change, with: ready)
        Log.app.notice("Text read after \(asked.duration(to: .now).milliseconds, format: .fixed(precision: 0)) ms: \(answer?.lines ?? -1) lines")
        Memory.releaseSoon()
        guard let answer else {
            fail(L.textFailed, nil)
            return nil
        }
        if !answer.isLate, answer.lines > 0 || !answer.links.isEmpty {
            // From the screen it is a capture of its own; from a picture that is there already, a copy.
            if case .piece = source { onUse?(.capture, Date()) } else { onUse?(.copy, Date()) }
        }
        guard showsPreview, preview.count == shown, overlay == nil else { return answer }
        guard !answer.isLate else {
            preview.show(.init(title: L.textLate, detail: L.textLateDetail), on: screen, onClick: {})
            return answer
        }
        let isEmpty = answer.lines == 0 && answer.links.isEmpty
        // Only an address of a web page opens; a code can hold anything.
        let link = answer.links.count == 1 ? answer.links.first.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil } : nil
        preview.show(.init(text: isEmpty ? nil : answer.start, title: isEmpty ? L.noText : L.textCopied(lines: answer.lines, links: answer.links.count),
                           detail: isEmpty ? L.noTextDetail : link == nil ? L.pasteText : L.openLink), on: screen) {
            if let link { NSWorkspace.shared.open(link) }
        }
        return answer
    }

    // MARK: Drawing

    /// A drawing that is ready but not on screen: the pointer has reached the preview, so a click is likely.
    private var prepared: (file: URL, process: WindowProcess)?

    private func prepareDrawing(on capture: Capture, screen: NSScreen, origin: CGPoint?) {
        guard prepared == nil, editor == nil, let file = capture.file, let process = startDrawing(on: capture, screen: screen, origin: origin, waits: true) else { return }
        prepared = (file, process)
    }

    private func dropPrepared() {
        prepared?.process.send("bitir 12")
        prepared = nil
    }

    func draw(on capture: Capture, screen: NSScreen, origin: CGPoint?) {
        let capture = newest(capture)
        guard editor == nil, overlay == nil, let file = capture.file else { return dropPrepared() }
        drawingAsked = .now
        if let ready = prepared, ready.file == file, ready.process.isRunning {
            prepared = nil
            editor = ready.process
            ready.process.send("goster")
            return
        }
        dropPrepared()
        editor = startDrawing(on: capture, screen: screen, origin: origin, waits: false)
        if editor == nil { fail(L.drawingFailed, nil) }
    }

    private var drawingAsked = ContinuousClock.now
    /// Milliseconds from the click to a drawing that takes clicks and keys, for the test runs.
    private(set) var lastDrawingOpen: Double?

    /// The drawing opens in its own process, which writes the picture with its marks to a file and says how it ended.
    private func startDrawing(on capture: Capture, screen: NSScreen, origin: CGPoint?, waits: Bool) -> WindowProcess? {
        guard let file = capture.file else { return nil }
        let result = recents.folder.appendingPathComponent("cizim-\(UUID().uuidString).png")
        try? FileManager.default.createDirectory(at: recents.folder, withIntermediateDirectories: true)
        return WindowProcess(WindowChild.editorArguments(file: file, screen: screen, origin: origin, result: result, waits: waits), onLine: { [weak self] line in
            guard let self else { return }
            let numbers = line.split(separator: " ").dropFirst().compactMap { Int($0) }
            guard line.hasPrefix("cizim "), numbers.count == 2 else { return }
            if drawing == nil {
                let took = drawingAsked.duration(to: .now).milliseconds
                lastDrawingOpen = took
                Log.app.notice("Drawing open after \(took, format: .fixed(precision: 0)) ms")
            }
            drawing = (numbers[0], numbers[1] == 1)
        }, onEnd: { [weak self] process, code in
            guard let self else { return }
            // One that was never shown ends without a word.
            if prepared?.process === process { prepared = nil }
            guard editor === process else { return }
            editor = nil
            drawing = nil
            let ending = WindowChild.endings[code]
            if ending == nil { fail(L.drawingFailed, nil) }
            guard let ending, ending != .cancel else { return }
            Task { await self.finishDrawing(result, on: capture, copies: ending == .copy, screen: screen, origin: origin) }
        })
    }

    /// The drawing's process has written the picture with its marks to `result`; it is copied or saved as the capture was.
    func finishDrawing(_ result: URL, on capture: Capture, copies: Bool, screen: NSScreen, origin: CGPoint?) async {
        await deliver({ fresh, small in
            guard (try? FileMove.put(result, at: fresh)) != nil else { return nil }
            try? FileMove.put(WindowChild.smallPicture(for: result), at: small)
            return .init(isCopied: false)
        }, copies: copies, saves: !copies, screen: screen, origin: origin, earlier: capture)
    }

    /// For the test runs.
    var editorProcess: WindowProcess? { editor }

    /// A click on one of the last captures: its picture, or its video file, goes to the clipboard.
    func copyAgain(_ capture: Capture) {
        let capture = newest(capture)
        guard let file = capture.file, let screen = NSScreen.underPointer else { return }
        Task {
            let isCopied = switch capture.kind {
            case .image: await Clipboard.copy(file, to: pasteboard)
            case .video: Clipboard.link(file, on: pasteboard)
            }
            // The menu shows what was there when it opened; the file may have gone since.
            guard isCopied else { return fail(L.copyFailed, nil, detail: L.copyFailedDetail) }
            onUse?(.copy, Date())
            let picture = await Thumbnails.picture(of: capture, in: recents)
            showPreview(of: capture, file: file, picture: picture, title: L.copied, screen: screen)
        }
    }

    /// The menu's item under the last captures: what a click on the preview does, for as long as the capture is there.
    func openRecent(_ capture: Capture) {
        let capture = newest(capture)
        guard overlay == nil, editor == nil, !isBusy, NSApp.modalWindow == nil else { return NSSound.beep() }
        // The menu shows what was there when it opened; the file may have gone since.
        guard let file = capture.file, FileManager.default.fileExists(atPath: file.path) else { return fail(L.recentGone, nil, detail: L.recentGoneDetail) }
        switch capture.kind {
        case .image: if let screen = NSScreen.underPointer { draw(on: capture, screen: screen, origin: nil) }
        case .video: open(file)
        }
        // After the drawing, which may be the one this preview has made ready.
        preview.dismiss()
    }

    /// The checks see where it would have led.
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// `origin` is where the picture was on its screen; the drawing opens there.
    private func showPreview(of capture: Capture, file: URL, picture: CGImage?, title: String, note: String? = nil, screen: NSScreen, origin: CGPoint? = nil) {
        guard showsPreview else { return }
        let isVideo = capture.kind == .video
        preview.show(.init(picture: picture, title: title, detail: isVideo ? L.previewOpen : L.previewDraw, note: note, file: file), on: screen, onNear: { [weak self] in
            if !isVideo { self?.prepareDrawing(on: capture, screen: screen, origin: origin) }
        }, onGone: { [weak self] in self?.dropPrepared() }, onText: isVideo ? nil : { [weak self] in
            Task { await self?.copyText(of: .file(file), screen: screen) }
        }, onClick: { [weak self] in
            if isVideo { self?.open(file) } else { self?.draw(on: capture, screen: screen, origin: origin) }
        })
    }

    // MARK: Video

    private func record(_ screen: NSScreen, rect: CGRect?) {
        isBusy = true
        Task {
            defer { isBusy = false }
            guard await hasRoom() else { return }
            do {
                let filter = try await engine.filter(for: screen.displayID)
                // ScreenCaptureKit counts from the display's top left.
                let area = rect.map { CGRect(x: $0.minX, y: screen.frame.height - $0.maxY, width: $0.width, height: $0.height) }
                try await startRecording(filter: filter, area: area)
                if let rect { recordingFrame = RecordingFrame(around: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)) }
            } catch { fail(L.recordingFailed, error) }
        }
    }

    func startRecording(filter: SCContentFilter, area: CGRect?) async throws {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = FileNaming.freeURL(in: folder, name: FileNaming.name(for: Date(), prefix: AppSettings.filePrefix), ext: "mp4")
        let sound = AppSettings.sound
        recordingNow = file
        atWork.append(.init(file: file, sound: sound.rawValue))
        do { try await recorder.start(filter: filter, rect: area, sound: sound, to: file) } catch {
            forget(file)
            throw error
        }
        showRecording { [weak self] in self?.recorder.duration ?? 0 }
        watchSpace(for: file)
    }

    // MARK: Room on the disk

    /// Asked before a recording: one that begins with too little ends in a file that doesn't open.
    func hasRoom() async -> Bool {
        guard let space = await space(at: folder()), !space.isEnoughToBegin else { return true }
        Log.app.error("Not recorded: \(space.usable) bytes usable, \(space.free) free")
        fail(L.noRoom, nil, detail: L.noRoomDetail(space.shown))
        return false
    }

    /// Not on the main thread: macOS takes 0.1 to 0.2 s for the answer, a sleeping disk or a server longer.
    private func space(at place: URL) async -> DiskSpace? {
        let ask = diskSpace
        return await Task.detached(priority: .utility) { ask(place) }.value
    }

    static var spacePause = Duration.seconds(10)
    private var spaceWatch: Task<Void, Never>?
    /// The recording that was stopped because its disk was filling up.
    private var outOfRoom: URL?

    /// Looks while something is recorded, and stops it while there is still room to close the file.
    private func watchSpace(for file: URL) {
        spaceWatch?.cancel()
        spaceWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.spacePause)
                guard !Task.isCancelled, let self, recorder.isRecording || film != nil else { return }
                guard let space = await space(at: file.deletingLastPathComponent()), !space.isEnoughToGoOn else { continue }
                // The person may have stopped it in the meantime.
                guard !Task.isCancelled, recorder.isRecording || film != nil else { return }
                Log.app.error("Recording stopped: \(space.usable) bytes usable, \(space.free) free")
                outOfRoom = file
                // Refused while something else is being done.
                while recorder.isRecording || film != nil, isBusy { try? await Task.sleep(for: .milliseconds(200)) }
                return stopRecording()
            }
        }
    }

    /// What is being recorded or finished now, written down for the next Kesit in case this one ends in the middle of it.
    private var atWork: [AppSettings.Recording] = [] { didSet { if marksRecordings { AppSettings.markRecording(atWork) } } }
    /// What an earlier Kesit left behind, until it has been looked at.
    private var interrupted: [AppSettings.Recording] = []
    /// The file of the last video that was begun.
    private var recordingNow: URL?

    private func forget(_ file: URL?) { atWork.removeAll { $0.file == file } }

    private func showRecording(_ duration: @escaping @MainActor () -> TimeInterval) {
        menu.showRecording(duration)
        // The clock makes the icon wider, and the place to stop must not be under the notch.
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard recorder.isRecording || film != nil, let screen = menu.screenHidingIcon else { return }
            notice.show(title: L.recordingTitle, detail: L.recordingDetail(StatusMenu.stopShortcut), on: screen) { [weak self] in self?.stopRecording() }
        }
    }

    /// Says it when the notch covers the icon, once in a run, and offers the way out.
    func checkIconPlace() {
        guard !toldAboutIcon, !recorder.isRecording, film == nil, let screen = menu.screenHidingIcon else { return }
        toldAboutIcon = true
        notice.show(title: L.hiddenTitle, detail: L.hiddenDetail, on: screen) { [weak self] in
            guard let self else { return }
            menu.moveNextToClock()
            Task {
                try? await Task.sleep(for: .seconds(1))
                if let screen = self.menu.screenHidingIcon { self.notice.show(title: L.hiddenTitle, detail: L.stillHiddenDetail, on: screen, onClick: nil) }
            }
        }
    }

    private var toldAboutIcon = false

    // MARK: Film

    /// The film being recorded, in its own process.
    private(set) var film: FilmProcess?
    /// The test runs look at the recording themselves.
    var onFilm: ((URL) -> Void)?

    func recordFilm(_ screen: NSScreen, rect: CGRect) {
        let folder = folder(), isWhole = rect == CGRect(origin: .zero, size: screen.frame.size)
        let area = isWhole ? nil : CGRect(x: rect.minX, y: screen.frame.height - rect.maxY, width: rect.width, height: rect.height)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var hasBegun = false
        let project = FilmProcess.newProject(in: folder), began = Date()
        atWork.append(.init(file: project, began: began))
        film = FilmProcess(project: project, screen: screen, area: area, sound: AppSettings.sound, onlyProcess: engine.isTesting ? ProcessInfo.processInfo.processIdentifier : nil, onStart: { [weak self] in
            guard let self else { return }
            hasBegun = true
            showRecording { [weak self] in self?.film?.duration ?? 0 }
            watchSpace(for: project)
            if !isWhole { recordingFrame = RecordingFrame(around: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)) }
        }, onEnd: { [weak self] isWhole, why in
            guard let self, film != nil else { return }
            film = nil
            forget(project)
            if hasBegun { endShowingRecording() }
            guard isWhole else {
                Log.app.error("Film: \(why ?? "", privacy: .public)")
                return fail(L.filmFailed, nil, detail: why)
            }
            onUse?(.record, began)
            if let onFilm { onFilm(project) } else { FilmProcess.edit(project) }
            if outOfRoom == project { tell(L.filmCutShort, L.stoppedForRoom) {} }
        })
        if film == nil {
            forget(project)
            fail(L.filmFailed, nil)
        }
    }

    func stopRecording() {
        if let film { return film.stop() }
        guard recorder.isRecording, !isBusy else { return }
        isBusy = true
        finishing += 1
        Task {
            defer { finishing -= 1 }
            do {
                let video = try await recorder.stop()
                isBusy = false
                // Without one it has ended by itself in the same moment, and that is told elsewhere.
                if let video { await recordingEnded(video, cutShort: false) }
            } catch {
                isBusy = false
                endShowingRecording()
                forget(recordingNow)
                fail(L.recordingFailed, error)
            }
        }
    }

    /// Videos that have been stopped and are not ready yet.
    private var finishing = 0

    /// Kesit must not go away now, or a video would stay behind unfinished.
    var hasVideoAtWork: Bool { recorder.isRecording || film != nil || finishing > 0 }

    private func endShowingRecording() {
        recordingFrame?.close()
        recordingFrame = nil
        notice.dismiss()
        menu.stopShowingRecording()
        Memory.releaseSoon()
    }

    /// What an earlier Kesit was recording when it ended suddenly. It stays on the mark with a count of the tries, beside
    /// what is recorded from now on.
    func takeOver(_ recordings: [AppSettings.Recording]) {
        interrupted = recordings.map { recording in
            var recording = recording
            recording.tries = (recording.tries ?? 0) + 1
            return recording
        }
        atWork += interrupted
    }

    /// One that three Kesits could not get to the end of is not opened by a fourth: it may be what ended them.
    static let mostTries = 3

    /// What can be watched comes back; what can't is said, once, and stays on the screen until the person has seen it. Each
    /// leaves the mark when it is done.
    func recover() async {
        while let recording = interrupted.first {
            interrupted.removeFirst()
            defer { forget(recording.file) }
            let file = recording.file, exists = FileManager.default.fileExists(atPath: file.path)
            let isTried = (recording.tries ?? 0) > Self.mostTries
            let isWhole = isTried ? false : await Recorder.isPlayable(recording.isFilm ? FilmProcess.video(of: file) : file)
            Log.app.notice("Interrupted \(recording.isFilm ? "film" : "video", privacy: .public): \(isWhole ? "can be watched" : exists ? "does not open" : "no file", privacy: .public)")
            onRecovered?(recording, isWhole)
            switch (recording.isFilm, isWhole) {
            case (true, true):
                onUse?(.record, recording.began)
                tell(L.filmFound, L.filmFoundDetail(file.lastPathComponent)) { FilmProcess.edit(file) }
            case (false, true):
                let video = Recorder.Recorded(file: file, sound: .init(rawValue: recording.sound) ?? .off, length: 0)
                // Among the last captures already: it was only being finished.
                if recents.list().contains(where: { $0.saved == file }) { _ = await VideoProcess.finish(video) }
                else { await recordingEnded(video, cutShort: true, began: recording.began) }
            case (_, false):
                let why = !exists ? L.recordingLostNoFile : isTried ? L.recordingTriedDetail(file.lastPathComponent) : L.recordingLostDetail(file.lastPathComponent)
                tell(recording.isFilm ? L.filmLost : L.recordingLost, why) {
                    if exists { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
            }
        }
    }

    /// For the headless check: what was found of a recording.
    var onRecovered: ((AppSettings.Recording, Bool) -> Void)?

    private func tell(_ title: String, _ detail: String, onClick: @escaping () -> Void) {
        guard showsPreview, let screen = NSScreen.underPointer ?? NSScreen.main else { return }
        notice.show(title: title, detail: detail, on: screen, stays: true, onClick: onClick)
    }

    /// The person can go on at once: the red icon is gone and the video is in its place. The preview comes when it is
    /// finished, which takes a moment.
    func recordingEnded(_ video: Recorder.Recorded?, cutShort: Bool, began: Date = Date()) async {
        endShowingRecording()
        guard let video else {
            forget(recordingNow)
            let isFull = await space(at: folder()).map { !$0.isEnoughToGoOn } ?? false
            return fail(L.recordingFailed, nil, detail: isFull ? L.diskIsFull : nil)
        }
        defer { forget(video.file) }
        let isOutOfRoom = outOfRoom == video.file
        onUse?(.record, began)
        let capture = Capture(kind: .video, saved: video.file)
        recents.keep(capture)
        finishingLength = video.length
        let screen = NSScreen.underPointer
        var shown = preview.count
        // A long one takes a few seconds; without a word the person would wonder where it went.
        let word = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, showsPreview, isFree(since: shown), let screen else { return }
            preview.show(.init(title: L.finishingVideo, detail: L.finishingVideoDetail), on: screen, onClick: {})
            shown = preview.count
        }
        let report = await VideoProcess.finish(video), isSilent = video.sound == .system && report?.isSilent == true
        word.cancel()
        onVideo?(report, isSilent)
        if isOutOfRoom { onOutOfRoom?(video.file) }
        guard let screen else { return }
        let picture = await Thumbnails.picture(of: capture, in: recents)
        // Not part of the work Kesit has to finish before it quits.
        Task {
            // The person may be choosing an area or have a newer capture in front of them; the video waits for its turn.
            while showsPreview, !isFree(since: shown) { try? await Task.sleep(for: .milliseconds(200)) }
            showPreview(of: capture, file: video.file, picture: picture, title: cutShort || isOutOfRoom ? L.recordingCutShort : L.videoSaved,
                        note: isOutOfRoom ? L.stoppedForRoom : isSilent ? L.videoSilent : nil, screen: screen)
        }
    }

    /// Nothing the person is looking at would be covered by a card, or cover it. `shown`: the last card that may be replaced.
    private func isFree(since shown: Int) -> Bool { overlay == nil && editor == nil && (preview.count == shown || preview.frame == nil) }

    /// How long the video was that is being finished, in seconds.
    private var finishingLength: TimeInterval = 0

    /// For the headless check: what was done to a video, and whether the preview says that it is silent.
    var onVideo: ((VideoFinisher.Report?, Bool) -> Void)?
    /// For the checks: a video that was stopped because the disk was filling up is in its place.
    var onOutOfRoom: ((URL) -> Void)?

    /// Finishes a running video before the app quits, or its file would be broken.
    func finishBeforeQuit() async {
        if let film {
            let limit = 15 + film.duration / 10
            film.stop()
            // Its end is written by its own process; Kesit waits so that the editor still opens.
            await wait(limit) { self.film == nil }
        }
        // Asked again and again: while something else is being done, stopping is refused.
        await wait(60 + max(recorder.duration, finishingLength) / 5) {
            self.stopRecording()
            return !self.recorder.isRecording && self.finishing == 0
        }
        // What is not ready by now is left to the next Kesit; the mark tells it which.
    }

    private func wait(_ seconds: Double, until isDone: () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(seconds)
        while !isDone(), .now < limit { try? await Task.sleep(for: .milliseconds(100)) }
    }

    // MARK: Trouble

    func fail(_ title: String, _ error: Error?, detail: String? = nil) {
        Log.app.error("\(title, privacy: .public): \(error.map { "\($0)" } ?? "", privacy: .public)")
        if let onFailure { return onFailure(title) }
        untold.append((title, detail ?? error?.localizedDescription ?? ""))
        tellTrouble()
    }

    private var untold: [(title: String, detail: String)] = []

    /// One alert after the other, and none while an area or a window is being chosen: it would lie under the selection and
    /// take its clicks. It comes when the selection is over.
    private func tellTrouble() {
        guard overlay == nil, !untold.isEmpty else { return }
        // From the event loop, not from here: an alert inside a task holds up every other task of Kesit's until it is
        // answered, and the next selection would not open. In this mode it also waits for the alert before it.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.overlay == nil, !self.untold.isEmpty else { return }
                let trouble = self.untold.removeFirst(), alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = trouble.title
                alert.informativeText = trouble.detail
                alert.addButton(withTitle: L.ok)
                NSApp.activate()
                alert.runModal()
                self.tellTrouble()
            }
        }
    }
}

extension Duration {
    var milliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}
