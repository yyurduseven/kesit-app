import AppKit
@preconcurrency import AVFoundation
import KesitVideo
@preconcurrency import ScreenCaptureKit

/// Records a screen, or a part of it, for a film: the pictures without the pointer, and beside them where the pointer
/// was and where it clicked. Which keys are pressed is neither asked for nor stored.
public final class FilmRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public enum Sound: String, Sendable { case off, system, microphone }

    public struct Request: Sendable {
        public var display: CGDirectDisplayID
        /// In points from the display's top left; nil takes the whole display.
        public var area: CGRect?
        public var sound: Sound
        /// The apps left out of the picture: Kesit's frame and its messages.
        public var leftOut: [String]
        /// For checks: records only this process's windows and nothing else of the screen.
        public var onlyProcess: pid_t?

        public init(display: CGDirectDisplayID, area: CGRect?, sound: Sound = .off, leftOut: [String] = [], onlyProcess: pid_t? = nil) {
            (self.display, self.area, self.sound, self.leftOut, self.onlyProcess) = (display, area, sound, leftOut, onlyProcess)
        }
    }

    public enum Trouble: Error, LocalizedError {
        /// `nothingRecorded` with what came instead of pictures.
        case noDisplay, nothingRecorded(String), failed(String)
        public var errorDescription: String? {
            switch self {
            case .noDisplay: T.noDisplay
            case let .nothingRecorded(instead): T.nothingRecorded(instead)
            case let .failed(why): why
            }
        }
    }

    public struct Outcome: Sendable {
        public let frames: Int
        public let clicks: Int
        public let duration: Double
        /// Pictures that came but couldn't be written in time.
        public let missed: Int
    }

    private let project: FilmProject
    private let queue = DispatchQueue(label: "kesit.film.kayit", qos: .userInteractive)
    private var stream: SCStream?
    private var sound = Sound.off
    private var writer: AVAssetWriter?
    private var pictures: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var sounds: AVAssetWriterInput?
    // Only touched on `queue`.
    private var first: CMTime?
    private var last = CMTime.invalid
    private var lastBuffer: CVPixelBuffer?
    private var frames = 0
    private var missed = 0
    /// What came without a picture, by kind: empty, unchanged, suspended…
    private var others: [String: Int] = [:]
    private var isEnding = false
    private var hasToldTrouble = false
    private var filler: (any DispatchSourceTimer)?
    /// The recording can't go on: its display was unplugged, or nothing can be written any more.
    private let onEnd: @Sendable () -> Void
    let watch = PointerWatch()
    /// Where the pointer's way is written while the recording goes on, away from the pictures.
    private let notes = DispatchQueue(label: "kesit.film.yol", qos: .utility)
    // Only touched on `notes`.
    private var noting: (any DispatchSourceTimer)?
    private var isNoted = false
    private var restsUntil = ContinuousClock.now

    public init(project: FilmProject, onEnd: @escaping @Sendable () -> Void = {}) { (self.project, self.onEnd) = (project, onEnd) }

    @MainActor
    public func start(_ request: Request) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == request.display }) else { throw Trouble.noDisplay }
        let filter: SCContentFilter
        if let process = request.onlyProcess {
            let own = content.applications.filter { $0.processID == process }
            // Without the app in it the filter is empty, and macOS sends not a single picture.
            if own.isEmpty { others["not listed"] = 1 }
            filter = SCContentFilter(display: display, including: own, exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { request.leftOut.contains($0.bundleIdentifier) }, exceptingWindows: [])
        }
        let scale = CGFloat(filter.pointPixelScale), whole = CGRect(origin: .zero, size: filter.contentRect.size), area = (request.area ?? whole).intersection(whole)
        // The encoder takes even sizes only.
        let width = max(2, Int(area.width * scale) / 2 * 2), height = max(2, Int(area.height * scale) / 2 * 2)
        let exact = CGRect(x: area.minX, y: area.minY, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = exact
        (configuration.width, configuration.height) = (width, height)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 8
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.capturesAudio = request.sound == .system
        configuration.captureMicrophone = request.sound == .microphone

        let writer = try open(width: width, height: height, scale: scale, sound: request.sound)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if request.sound == .system { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if request.sound == .microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        self.stream = stream
        // The display's place among all screens, counted from the top as Quartz does.
        let place = CGDisplayBounds(request.display)
        watch.start(area: exact.offsetBy(dx: place.minX, dy: place.minY))
        do { try await stream.startCapture() } catch {
            watch.stop()
            writer.cancelWriting()
            throw error
        }
        startFilling()
        startNoting()
    }

    /// The project's folder and the file in it, ready for pictures. The tests go on from here with pictures of their own.
    @discardableResult
    func open(width: Int, height: Int, scale: CGFloat, sound: Sound) throws -> AVAssetWriter {
        self.sound = sound
        try FileManager.default.createDirectory(at: project.folder, withIntermediateDirectories: true)
        try project.save(FilmProject.Info(scale: scale))
        let writer = try AVAssetWriter(outputURL: project.video, fileType: .mov)
        // Should the Mac stop suddenly, what was recorded until then still opens; at most the last two seconds are missing.
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        writer.initialMovieFragmentInterval = CMTime(value: 1, timescale: 1)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(width: width, height: height))
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        pictures = input
        if sound != .off {
            let sounds = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
            sounds.expectsMediaDataInRealTime = true
            writer.add(sounds)
            self.sounds = sounds
        }
        guard writer.startWriting() else { throw writer.error ?? Trouble.failed(T.notOpened) }
        self.writer = writer
        return writer
    }

    /// For the tests: what the stream and the timer do, in the place where they do it.
    func onQueue(_ work: () -> Void) { queue.sync(execute: work) }

    /// A screen that stands still sends nothing. A picture twice a second keeps the video easy to search and shows how
    /// long the stillness lasted. Not on the main actor: a closure made there traps when the queue calls it.
    private nonisolated func startFilling() {
        let filler = DispatchSource.makeTimerSource(queue: queue)
        filler.schedule(deadline: .now() + 0.5, repeating: 0.25)
        filler.setEventHandler { [weak self] in self?.fill(at: CMClockGetTime(CMClockGetHostTimeClock())) }
        filler.resume()
        queue.sync { self.filler = filler }
    }

    /// The video is written in pieces and survives a crash; without the pointer's way beside it the film would have neither
    /// pointer nor zooms. So that is written every two seconds as well.
    private nonisolated func startNoting() {
        let timer = DispatchSource.makeTimerSource(queue: notes)
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(300))
        timer.setEventHandler { [weak self] in self?.note(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds) }
        timer.resume()
        notes.sync { self.noting = timer }
    }

    /// Writes the way until now. In a long recording it is long, so the next one waits twenty times as long as this one took.
    private func note(at now: Double) {
        guard !isNoted, .now >= restsUntil, let track = watch.soFar(at: now) else { return }
        let began = ContinuousClock.now
        try? project.save(track)
        restsUntil = .now + began.duration(to: .now) * 20
    }

    /// For the tests: what the timer does.
    func noteNow(at time: CMTime) { notes.sync { note(at: time.seconds) } }

    /// The whole way, written last: nothing written on the way may come after it.
    private func saveWhole(_ track: PointerTrack) -> Result<Void, any Error> {
        notes.sync {
            isNoted = true
            noting?.cancel()
            return Result { try project.save(track) }
        }
    }

    static func videoSettings(width: Int, height: Int) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                // Near the original: this file is only the source of the film.
                AVVideoAverageBitRateKey: min(120_000_000, Int(Double(width * height * 60) * 0.12)), AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalDurationKey: 1, AVVideoAllowFrameReorderingKey: false,
            ],
        ]
    }

    // MARK: Pictures and sound

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isEnding else { return }
        guard CMSampleBufferDataIsReady(sample) else {
            others["not ready", default: 0] += 1
            return
        }
        guard type == .screen else {
            if let first, CMSampleBufferGetPresentationTimeStamp(sample) >= first, let sounds, sounds.isReadyForMoreMediaData { sounds.append(sample) }
            return
        }
        let notes = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let status = (notes?[.status] as? Int).flatMap(SCFrameStatus.init)
        guard status == .complete, let buffer = CMSampleBufferGetImageBuffer(sample) else {
            // Told only when nothing else came, as macOS's own words for it.
            let name = switch status {
            case .complete: "no image"
            case .idle: "idle"
            case .blank: "blank"
            case .suspended: "suspended"
            case .started: "started"
            case .stopped: "stopped"
            default: "unknown"
            }
            others[name, default: 0] += 1
            return
        }
        add(buffer, at: CMSampleBufferGetPresentationTimeStamp(sample))
    }

    func add(_ buffer: CVPixelBuffer, at time: CMTime) {
        if first == nil {
            first = time
            writer?.startSession(atSourceTime: time)
            watch.began(at: time.seconds)
        }
        // The newest there is, also when it can't be written: it may be the last change before a long stillness, and what
        // fills that has to show it.
        lastBuffer = buffer
        guard !last.isValid || time > last, let pictures, let adaptor else { return }
        guard pictures.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time) else {
            missed += 1
            // The disk is full or gone. Going on would only count time that is recorded nowhere.
            if let writer, writer.status != .writing, !hasToldTrouble {
                hasToldTrouble = true
                onEnd()
            }
            return
        }
        frames += 1
        last = time
    }

    /// A picture says when it was shown and comes a moment later. The one that fills a stillness is dated back, so that it
    /// can't take the place of a change that is on its way.
    func fill(at now: CMTime) {
        guard !isEnding, let lastBuffer else { return }
        if CMTimeSubtract(now, last).seconds > 0.5 { add(lastBuffer, at: CMTimeSubtract(now, CMTime(value: 1, timescale: 4))) }
    }

    /// Ends the recording and writes the pointer's way beside it.
    public func finish() async throws -> Outcome {
        watch.stop()
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        try? await stream?.stopCapture()
        let outcome = try await close(at: now)
        // A microphone records speech as quietly as it comes. Should raising it fail, the recording stays as it is.
        if sound == .microphone { _ = try? await VideoFinisher.finish(project.video, sound: .microphone) }
        return outcome
    }

    func close(at now: CMTime) async throws -> Outcome {
        try await withCheckedThrowingContinuation { done in
            queue.async { [self] in
                filler?.cancel()
                guard let writer, let first, let lastBuffer else {
                    writer?.cancelWriting()
                    return done.resume(throwing: Trouble.nothingRecorded(others.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
                }
                // The film lasts until the person stopped it, also when the screen stood still at the end.
                if CMTimeSubtract(now, last).seconds > 1 / 60 { add(lastBuffer, at: now) }
                isEnding = true
                let end = max(now, last), track = watch.track(until: CMTimeSubtract(end, first).seconds)
                // First, and whatever becomes of the video: what is in the file until a failure opens, and needs it.
                let saved = saveWhole(track)
                guard writer.status == .writing else { return done.resume(throwing: writer.error ?? Trouble.failed(T.notWritten)) }
                pictures?.markAsFinished()
                sounds?.markAsFinished()
                writer.endSession(atSourceTime: end)
                let shared = Shared(writer)
                writer.finishWriting { [self] in
                    guard shared.value.status == .completed else { return done.resume(throwing: shared.value.error ?? Trouble.failed(T.endNotWritten)) }
                    done.resume(with: saved.map { Outcome(frames: frames, clicks: track.clicks.count, duration: CMTimeSubtract(end, first).seconds, missed: missed) })
                }
            }
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) { onEnd() }
}

/// Follows the pointer: where it is, asked for 120 times a second, and when its button goes down and up. On a busy Mac
/// the events of a movement come far apart (34 a second were seen), so only the clicks are taken from events, and mouse
/// clicks are the only events it asks macOS for.
final class PointerWatch: @unchecked Sendable {
    static let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
    private let lock = NSLock()
    private var area = CGRect.zero
    private var begin: Double?
    private var track = PointerTrack()
    private var shape = PointerTrack.Shape.arrow
    private var monitors: [Any] = []
    private var shapes: Timer?
    private var places: (any DispatchSourceTimer)?

    @MainActor
    func start(area: CGRect) {
        setArea(area)
        note(CGEvent(source: nil)?.location ?? .zero, at: ProcessInfo.processInfo.systemUptime)
        let take: (NSEvent) -> Void = { [weak self] event in
            guard let self, let place = event.cgEvent?.location else { return }
            note(place, at: event.timestamp)
            switch event.type {
            case .leftMouseDown, .rightMouseDown: click(place, at: event.timestamp)
            case .leftMouseUp, .rightMouseUp: release(at: event.timestamp)
            default: break
            }
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: Self.events, handler: take) { monitors.append(monitor) }
        follow()
        // Every app sets the pointer's shape by itself and nobody tells; looking ten times a second is enough.
        shapes = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func setArea(_ area: CGRect) { lock.withLock { self.area = area } }

    /// Not on the main actor, whose closures trap on another queue.
    private nonisolated func follow() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "kesit.film.imlec", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: 1 / 120, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, let place = CGEvent(source: nil)?.location else { return }
            move(to: place, at: ProcessInfo.processInfo.systemUptime)
        }
        timer.resume()
        lock.withLock { places = timer }
    }

    /// Only where it changed: a pointer that stands still needs one sample.
    func move(to place: CGPoint, at time: Double) {
        lock.withLock {
            let place = relative(place)
            guard track.samples.last.map({ $0.x != place.x || $0.y != place.y }) ?? true else { return }
            track.samples.append(.init(time: time, x: place.x, y: place.y, shape: shape))
        }
    }

    @MainActor
    private func look() {
        guard let now = NSCursor.currentSystem else { return }
        let seen: PointerTrack.Shape = Self.isLike(now, .pointingHand) ? .hand : Self.isLike(now, .iBeam) ? .text : .arrow
        let changed = lock.withLock { () -> CGPoint? in
            guard seen != shape, let last = track.samples.last else { return nil }
            shape = seen
            return CGPoint(x: last.x, y: last.y)
        }
        if let changed { lock.withLock { track.samples.append(.init(time: ProcessInfo.processInfo.systemUptime, x: changed.x, y: changed.y, shape: seen)) } }
    }

    @MainActor
    private static func isLike(_ one: NSCursor, _ other: NSCursor) -> Bool {
        other.image.size.width > 0 && one.image.size == other.image.size && one.hotSpot == other.hotSpot
    }

    /// The first picture's moment, on the clock of the events.
    func began(at time: Double) { lock.withLock { begin = time } }

    /// Place in the recorded area, 0…1 from the top left.
    private func relative(_ place: CGPoint) -> CGPoint { CGPoint(x: (place.x - area.minX) / max(1, area.width), y: (place.y - area.minY) / max(1, area.height)) }

    func note(_ place: CGPoint, at time: Double) {
        lock.withLock {
            let place = relative(place)
            track.samples.append(.init(time: time, x: place.x, y: place.y, shape: shape))
        }
    }

    func click(_ place: CGPoint, at time: Double) {
        lock.withLock {
            let place = relative(place)
            track.clicks.append(.init(time: time, x: place.x, y: place.y))
        }
    }

    func release(at time: Double) {
        lock.withLock {
            guard let last = track.clicks.indices.last, track.clicks[last].time <= time else { return }
            track.clicks[last].end = max(time, track.clicks[last].time + 0.05)
        }
    }

    func stop() {
        lock.withLock { places?.cancel() }
        DispatchQueue.main.async { [self] in
            monitors.forEach { NSEvent.removeMonitor($0) }
            monitors = []
            shapes?.invalidate()
        }
    }

    /// A click this close to the end is the one that stopped the recording. It is not part of what the film shows.
    static let stopClick = 0.6

    /// What was seen until `now`, on the clock of the events; nil before the first picture.
    func soFar(at now: Double) -> PointerTrack? { lock.withLock { begin }.map { track(until: now - $0) } }

    /// What was seen, counted from the first picture.
    func track(until end: Double) -> PointerTrack {
        lock.withLock {
            guard let begin else { return PointerTrack() }
            let samples = track.samples.map { PointerTrack.Sample(time: $0.time - begin, x: $0.x, y: $0.y, shape: $0.shape) }.sorted { $0.time < $1.time }
            let before = samples.last { $0.time <= 0 }.map { PointerTrack.Sample(time: 0, x: $0.x, y: $0.y, shape: $0.shape) }
            return PointerTrack(samples: (before.map { [$0] } ?? []) + samples.filter { $0.time > 0 && $0.time <= end },
                                clicks: track.clicks.map { .init(time: $0.time - begin, x: $0.x, y: $0.y, end: min(end, $0.end - begin)) }.filter { $0.time >= 0 && $0.time < end - Self.stopClick })
        }
    }
}
