import CoreGraphics
import Foundation
import KesitCore

/// A copy of the app that does one job and ends. What the PNG encoder, the clipboard and the text recognizer leave
/// behind in memory goes with it, and the menu bar app stays small.
enum HelperProcess {
    struct Outcome: Sendable {
        let code: Int32
        let output: Data
    }

    /// The headless check puts a helper that fails here.
    @MainActor static var executable: () -> URL? = { Bundle.main.executableURL }

    /// Runs the job; nil when it couldn't start. `piece` goes to its input as raw pixels, straight from the memory
    /// ScreenCaptureKit wrote them to. A helper that hangs is stopped after `limit` seconds.
    static func run(_ arguments: [String], piece: PictureProcess.Piece? = nil, limit: TimeInterval = 60) async -> Outcome? {
        guard let helper = await Running(arguments, takesPicture: piece != nil) else { return nil }
        return await helper.finish(piece, limit: limit)
    }

    /// A helper at work. One that takes a picture can be started before there is one, to be ready when it comes.
    final class Running: @unchecked Sendable {
        private let process = Process()
        private let input: Pipe?
        private let output = Pipe()
        private let lock = NSLock()
        private var outcome: Outcome?
        private var waiting: CheckedContinuation<Outcome, Never>?

        @MainActor
        init?(_ arguments: [String], takesPicture: Bool) {
            input = takesPicture ? Pipe() : nil
            guard let executable = HelperProcess.executable() else { return nil }
            process.executableURL = executable
            process.arguments = arguments
            if let input { process.standardInput = input } else { process.standardInput = FileHandle.nullDevice }
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [output, weak self] ended in
                // Its output has to be short: it is read only now.
                let said = (try? output.fileHandleForReading.readToEnd()) ?? nil
                self?.end(Outcome(code: ended.terminationReason == .exit ? ended.terminationStatus : -1, output: said ?? Data()))
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                return nil
            }
            // Only the helper uses these ends. With this side's copies left open, writing to a dead helper would wait forever.
            try? output.fileHandleForWriting.close()
            try? input?.fileHandleForReading.close()
        }

        /// Sends the picture and waits for the end. Without one, a helper that waits for a picture ends by itself.
        func finish(_ piece: PictureProcess.Piece?, header: Data = Data(), limit: TimeInterval) async -> Outcome {
            let watch = DispatchSource.makeTimerSource(queue: .global())
            watch.schedule(deadline: .now() + limit)
            watch.setEventHandler { [process] in if process.isRunning { process.terminate() } }
            watch.resume()
            defer { watch.cancel() }
            if let input {
                await withCheckedContinuation { done in
                    DispatchQueue.global(qos: .userInitiated).async {
                        // If the other side is gone the write fails, and its exit code tells the rest.
                        if let piece {
                            try? input.fileHandleForWriting.write(contentsOf: header)
                            piece.screen.send(piece.rect, to: input.fileHandleForWriting.fileDescriptor)
                        }
                        try? input.fileHandleForWriting.close()
                        done.resume()
                    }
                }
            }
            return await withCheckedContinuation { done in
                let ended = lock.withLock { () -> Outcome? in
                    if outcome == nil { waiting = done }
                    return outcome
                }
                if let ended { done.resume(returning: ended) }
            }
        }

        /// No picture will come.
        func giveUp() { try? input?.fileHandleForWriting.close() }

        private func end(_ outcome: Outcome) {
            let waiting = lock.withLock { () -> CheckedContinuation<Outcome, Never>? in
                self.outcome = outcome
                defer { self.waiting = nil }
                return self.waiting
            }
            waiting?.resume(returning: outcome)
        }
    }

    /// The helper's side: the end, at once. The usual `exit` takes the process apart while macOS's recognizer still
    /// compiles its model on another thread, and one in eight helpers crashed there, after its work was done. Everything
    /// that has to last (files, the clipboard, the answer in the pipe) is with macOS by then.
    static func end(_ code: Int32) -> Never { _exit(code) }

    /// The helper's side: that many bytes of its input. Ends the process if fewer come.
    static func input(_ count: Int) -> UnsafeMutableRawPointer {
        guard let memory = malloc(count) else { end(3) }
        var filled = 0
        while filled < count {
            let got = read(STDIN_FILENO, memory + filled, count - filled)
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { end(4) }
            filled += got
        }
        return memory
    }

    /// The helper's side: the picture that came in as raw pixels. Ends the process if it is not whole.
    static func pictureFromInput(width: Int, height: Int) -> CGImage {
        guard width > 0, height > 0, width <= 100_000, height <= 100_000 else { end(2) }
        let count = width * height * 4, memory = input(count)
        guard let provider = CGDataProvider(dataInfo: nil, data: memory, size: count, releaseData: { _, _, _ in }),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: FrozenScreen.space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { end(5) }
        return image
    }
}
