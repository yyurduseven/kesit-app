import Foundation
import KesitVideo

/// Finishes a recorded video in a process of its own: the pictures last as long as the sound, a microphone's speech gets
/// loud enough to hear, and a sound track with nothing in it is noticed. Decoding sound and writing it again would leave
/// tens of MB behind in the menu bar app.
enum VideoProcess {
    /// Nil when it didn't work out; the video is then as macOS recorded it, whole and playable.
    @MainActor
    static func finish(_ video: Recorder.Recorded) async -> VideoFinisher.Report? {
        // An hour of speech takes half a minute, or two on a busy Mac. The limit is only for a process that hangs.
        let began = ContinuousClock.now, outcome = await HelperProcess.run(["-Bitir", video.file.path, video.sound.rawValue, "\(video.length)"], limit: 120 + video.length / 5)
        guard let outcome, outcome.code == 0, let report = try? JSONDecoder().decode(VideoFinisher.Report.self, from: outcome.output) else {
            Log.app.error("Video not finished: \(outcome?.code ?? -1) \(outcome.map { String(decoding: $0.output, as: UTF8.self) } ?? "", privacy: .public)")
            return nil
        }
        Log.app.notice("Video finished in \(began.duration(to: .now).milliseconds, format: .fixed(precision: 0)) ms: \(String(decoding: outcome.output, as: UTF8.self), privacy: .public)")
        return report
    }

    /// The short-lived copy's whole work. Called before the app sets anything else up.
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.count == 5, arguments[1] == "-Bitir" else { return }
        guard let sound = VideoFinisher.Sound(rawValue: arguments[3]), let length = Double(arguments[4]) else { exit(2) }
        let file = URL(fileURLWithPath: arguments[2])
        func say(_ data: Data) { try? FileHandle.standardOutput.write(contentsOf: data) }
        Task.detached {
            do {
                say(try JSONEncoder().encode(try await VideoFinisher.finish(file, sound: sound, length: length)))
                HelperProcess.end(0)
            } catch {
                say(Data("\(error)".utf8))
                HelperProcess.end(1)
            }
        }
        dispatchMain()
    }
}
