import AppKit
@preconcurrency import AVFoundation
import KesitCore
@preconcurrency import ScreenCaptureKit

/// Screen videos: ScreenCaptureKit captures, encodes and writes the MP4 itself, so no frame passes through the app. What
/// that file still lacks is added afterwards (VideoProcess).
@MainActor
final class Recorder: NSObject {
    /// A complete file, and what is needed to finish it.
    struct Recorded {
        let file: URL
        let sound: AppSettings.Sound
        /// From the first picture to the end, in seconds. A Mac asleep records nothing, so sleep doesn't count.
        let length: TimeInterval
    }

    /// One recording, from its start until its file is complete.
    private final class Run {
        typealias Moment = SuspendingClock.Instant
        let stream: SCStream
        let output: SCRecordingOutput
        let file: URL
        let sound: AppSettings.Sound
        /// When capturing began; nil until then. What goes wrong before that is told by `start`.
        var started: Moment?
        /// When macOS began to write.
        var began: Moment?
        /// When it was told to end, or did so by itself. Only the first of the two counts, and only that one is told.
        var ended: Moment?
        var isComplete = false
        var failure: Error?
        /// Who waits for the beginning or for the file.
        var waiting: [CheckedContinuation<Void, Never>] = []

        init(stream: SCStream, output: SCRecordingOutput, file: URL, sound: AppSettings.Sound) { (self.stream, self.output, self.file, self.sound) = (stream, output, file, sound) }

        func wake() {
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private var run: Run?

    /// The recording ended without the person stopping it (the display went away, or macOS's own stop button).
    var onCutShort: ((Recorded?) -> Void)?

    /// Until the file is complete.
    var isRecording: Bool { run != nil }
    var duration: TimeInterval { run.flatMap { run in run.started.map { $0.duration(to: run.ended ?? .now) / .seconds(1) } } ?? 0 }

    /// Records part of a display (`rect` in the display's points from its top left) or all of what the filter covers.
    func start(filter: SCContentFilter, rect: CGRect?, sound: AppSettings.Sound, to file: URL, includesOwnSound: Bool = false) async throws {
        let video = Geometry.videoArea(rect ?? CGRect(origin: .zero, size: filter.contentRect.size), scale: CGFloat(filter.pointPixelScale))
        let configuration = SCStreamConfiguration()
        configuration.width = video.width
        configuration.height = video.height
        if rect != nil { configuration.sourceRect = video.area }
        configuration.captureResolution = .best
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.showsCursor = true
        configuration.capturesAudio = sound == .system
        configuration.excludesCurrentProcessAudio = !includesOwnSound
        configuration.captureMicrophone = sound == .microphone
        // Video players expect these colors; the display's own space would look washed out in some of them.
        configuration.colorSpaceName = CGColorSpace.sRGB

        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = file
        recording.outputFileType = .mp4
        recording.videoCodecType = .h264
        let output = SCRecordingOutput(configuration: recording, delegate: self)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addRecordingOutput(output)
        let run = Run(stream: stream, output: output, file: file, sound: sound)
        self.run = run
        do {
            try await stream.startCapture()
            // It may have failed in the same moment, for instance because the file can't be written.
            if run.ended != nil {
                Task { try? await stream.stopCapture() }
                throw run.failure ?? Unfinished()
            }
            run.started = .now
        } catch {
            // What macOS may still say of it is no longer heard: the person learns it from here.
            self.run = nil
            throw error
        }
    }

    /// Stops and waits until the file is complete. A file that can't be played is never given back as a video. Nil when the
    /// recording has ended by itself: `onCutShort` tells of that one.
    func stop() async throws -> Recorded? {
        guard let run, run.ended == nil else { return nil }
        // Stopped at once, before the first picture came: macOS then fails and leaves no file. It says that it has begun a
        // little before that picture is written, so a moment has to pass after it.
        if run.began == nil { await wait(2, for: run) { $0.began != nil || $0.ended != nil } }
        for _ in 0..<40 where run.ended == nil && !Self.hasPicture(run) { try? await Task.sleep(for: .milliseconds(50)) }
        guard run.ended == nil else { return nil }
        run.ended = .now
        try? await run.stream.stopCapture()
        return try await complete(run)
    }

    private static func hasPicture(_ run: Run) -> Bool {
        // Its own count goes up only once a second; 40 ms were always enough.
        run.output.recordedDuration.seconds > 0 || run.began.map { $0.duration(to: .now) > .milliseconds(300) } ?? false
    }

    struct Unfinished: LocalizedError {
        var errorDescription: String? { L.recordingUnfinished }
    }

    private func complete(_ run: Run) async throws -> Recorded {
        // Without the limit, a finish that never comes would leave the menu bar icon red for good.
        await wait(30, for: run) { $0.isComplete }
        let isVideo = await Self.isPlayable(run.file)
        if self.run === run { self.run = nil }
        guard isVideo else { throw run.failure ?? Unfinished() }
        let end = run.ended ?? .now
        return Recorded(file: run.file, sound: run.sound, length: (run.began ?? run.started ?? end).duration(to: end) / .seconds(1))
    }

    private func wait(_ seconds: Double, for run: Run, until isDone: (Run) -> Bool) async {
        let limit = Date().addingTimeInterval(seconds)
        while !isDone(run), Date() < limit {
            let alarm = Task {
                try? await Task.sleep(for: .seconds(max(0, limit.timeIntervalSinceNow)))
                if !Task.isCancelled { run.wake() }
            }
            await withCheckedContinuation { run.waiting.append($0) }
            alarm.cancel()
        }
    }

    /// Size alone says nothing: an MP4 whose end was never written has all its frames and still doesn't open.
    nonisolated static func isPlayable(_ file: URL) async -> Bool {
        let asset = AVURLAsset(url: file)
        guard let (playable, duration, tracks) = try? await asset.load(.isPlayable, .duration, .tracks) else { return false }
        return playable && duration.seconds > 0 && tracks.contains { $0.mediaType == .video }
    }

    /// What macOS tells of the recording that runs now; a word about an earlier one comes too late to matter.
    private func told(_ of: @escaping (Run) -> Bool, _ change: (Run) -> Void, ends: Bool = true) {
        guard let run, of(run) else { return }
        change(run)
        run.wake()
        guard ends, run.ended == nil else { return }
        run.ended = .now
        // `start` is still waiting for macOS and will tell it.
        guard run.started != nil else { return }
        Log.app.error("Recording ended by itself: \(run.failure?.localizedDescription ?? "", privacy: .public)")
        Task {
            // Only its file may have ended, and the stream still run.
            Task { try? await run.stream.stopCapture() }
            onCutShort?(try? await complete(run))
        }
    }

    /// Asks for the microphone the first time it is chosen, not in the middle of a recording.
    static func requestMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
    static var microphoneDenied: Bool { [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) }
}

extension Recorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        Task { @MainActor in self.told({ $0.stream === stream }) { $0.failure = $0.failure ?? error } }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        Task { @MainActor in self.told({ $0.output === recordingOutput }) { ($0.failure, $0.isComplete) = (error, true) } }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let now = SuspendingClock.now
        Task { @MainActor in self.told({ $0.output === recordingOutput }, { $0.began = now }, ends: false) }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.told({ $0.output === recordingOutput }) { $0.isComplete = true } }
    }
}

/// A red frame around the area being recorded. It lies outside the area, and the app's windows aren't recorded.
@MainActor
final class RecordingFrame {
    private let panel: NSPanel

    /// `rect` in AppKit's screen coordinates.
    init(around rect: CGRect) {
        let width: CGFloat = 3
        panel = NSPanel(contentRect: rect.insetBy(dx: -width, dy: -width), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderWidth = width
        view.layer?.borderColor = NSColor.systemRed.cgColor
        panel.contentView = view
        panel.orderFrontRegardless()
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }
}
