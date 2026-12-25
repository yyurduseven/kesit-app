@preconcurrency import AVFoundation

/// Gives a recorded video what macOS leaves undone. A screen that stands still sends no pictures, so the recording's
/// pictures end with the last change while its sound goes on; and a microphone is recorded as quietly as it comes. The
/// pictures are never encoded again, and the system's sound stays byte for byte.
public enum VideoFinisher {
    public enum Sound: String, Sendable { case off, system, microphone }

    /// What was found and done, as one line of JSON between two processes.
    public struct Report: Codable, Equatable, Sendable {
        /// Sound was asked for, and nothing can be heard from beginning to end; there may not even be a track for it.
        public var isSilent = false
        /// The end of the pictures and of the sound, in seconds, now.
        public var pictures = 0.0
        public var sound: Double?
        /// The pictures' end as it was recorded.
        public var recordedPictures = 0.0
        /// Of the microphone's sound: LUFS of the whole before and after, the highest peak after in dBTP, and by how many dB
        /// the speech rose. Nil when it was left alone.
        public var loudnessBefore: Double?
        public var loudnessAfter: Double?
        public var peakAfter: Double?
        public var boost: Double?
        public var hasVoice: Bool?
        /// Why the microphone's sound stayed as it was recorded, if raising it failed.
        public var trouble: String?
        public init() {}
    }

    public enum Trouble: Error { case noPictures, unreadable, unwritable }

    /// No peak may come out higher than this, in dBTP.
    public static let highest = -1.0
    /// Below this nobody hears anything, in dB of full scale.
    static let inaudible = -70.0

    /// `length`: how long the recording ran. It counts only when there is no sound to tell the end. The file changes in
    /// one step or not at all; whatever goes wrong, the recording stays as it was.
    public static func finish(_ file: URL, sound: Sound, length: Double? = nil) async throws -> Report {
        var report = Report()
        let movie = try MovieFile(file)
        guard movie.hasPictures, let recorded = try movie.end(ofPictures: true) else { throw Trouble.noPictures }
        report.recordedPictures = recorded
        let soundEnd = movie.hasSound ? try movie.end(ofPictures: false) : nil

        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: file, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // The voice first; if that fails the pictures still get their end.
        var voice: MovieFile?
        if soundEnd != nil {
            if sound == .microphone {
                do {
                    if let raised = try await raiseVoice(in: file, clock: movie.timescale, folder: folder, report: &report) {
                        let made = try MovieFile(raised)
                        // As long as it was, or the words would slide away from the pictures.
                        guard let soundEnd, let end = try made.end(ofPictures: false), abs(end - soundEnd) < 0.05 else { throw Trouble.unwritable }
                        voice = made
                    }
                } catch {
                    (report.loudnessAfter, report.peakAfter, report.boost, report.trouble) = (nil, nil, nil, "\(error)")
                }
            } else { report.isSilent = try await isSilent(file) }
        } else { report.isSilent = sound != .off }
        // Never shorter than macOS made it: its own end may lie a little after the last sound.
        let end = max(recorded, try movie.length, try voice?.end(ofPictures: false) ?? soundEnd ?? length ?? recorded)
        (report.pictures, report.sound) = (end, try voice?.end(ofPictures: false) ?? soundEnd)
        guard voice != nil || end - recorded > 0.005 else { return report }
        try movie.extendPictures(to: end)
        let made = folder.appendingPathComponent("video").appendingPathExtension(file.pathExtension)
        try movie.write(to: made, sound: voice)
        guard try await isWhole(made, end: end, sound: soundEnd != nil) else { throw Trouble.unwritable }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: made)
        return report
    }

    /// macOS itself reads the new file before it takes the old one's place.
    private static func isWhole(_ file: URL, end: Double, sound: Bool) async throws -> Bool {
        let asset = AVURLAsset(url: file), (playable, duration, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
        return playable && abs(duration.seconds - end) < 0.05 && tracks.contains { $0.mediaType == .video } && tracks.contains { $0.mediaType == .audio } == sound
    }

    // MARK: Sound

    /// The sound of a file as numbers, piece by piece.
    private static func open(_ file: URL) async throws -> (reader: AVAssetReader, output: AVAssetReaderTrackOutput, channels: Int)? {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let format = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription
        let channels = min(2, max(1, Int(format?.mChannelsPerFrame ?? 2))), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SoundSurvey.rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { throw Trouble.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Trouble.unreadable }
        return (reader, output, channels)
    }

    /// Hands over each piece's samples, which may be changed in place; `take` returns false to end early.
    private static func each(_ reader: AVAssetReader, _ output: AVAssetReaderTrackOutput, _ take: (CMSampleBuffer, UnsafeMutableBufferPointer<Float>) throws -> Bool) throws {
        var goesOn = true
        while goesOn {
            goesOn = try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                guard let block = CMSampleBufferGetDataBuffer(sample), CMBlockBufferGetDataLength(block) > 0 else { return true }
                var length = 0, whole = 0, pointer: UnsafeMutablePointer<CChar>?
                guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &length, totalLengthOut: &whole, dataPointerOut: &pointer) == noErr, length == whole, let pointer else { throw Trouble.unreadable }
                return try pointer.withMemoryRebound(to: Float.self, capacity: whole / 4) { try take(sample, UnsafeMutableBufferPointer(start: $0, count: whole / 4)) }
            }
        }
        if reader.status == .failed { throw reader.error ?? Trouble.unreadable }
        reader.cancelReading()
    }

    /// Ends at the first sound that can be heard.
    static func isSilent(_ file: URL) async throws -> Bool {
        guard let (reader, output, _) = try await open(file) else { return false }
        let limit = Float(pow(10, inaudible / 20))
        var isSilent = true
        try each(reader, output) { _, samples in
            isSilent = !samples.contains { abs($0) > limit }
            return isSilent
        }
        return isSilent
    }

    public static func survey(_ file: URL) async throws -> SoundSurvey? {
        guard let (reader, output, channels) = try await open(file) else { return nil }
        var survey = SoundSurvey(channels: channels)
        try each(reader, output) { _, samples in
            survey.add(UnsafeBufferPointer(samples))
            return true
        }
        survey.finish()
        return survey
    }

    /// Writes the raised sound into a file of its own; nil when it is right as it is.
    private static func raiseVoice(in file: URL, clock: UInt64, folder: URL, report: inout Report) async throws -> URL? {
        guard let survey = try await survey(file) else { return nil }
        report.isSilent = survey.peak < inaudible
        report.loudnessBefore = survey.loudness
        // The encoder lets some peaks grow, so the plan stays below the limit; if one still passes it, once more and lower.
        var ceiling = highest - 0.5
        for attempt in 1...3 {
            guard !report.isSilent, let plan = VoicePlan(survey, ceiling: ceiling) else { return nil }
            (report.hasVoice, report.boost) = (plan.hasVoice, plan.boost)
            if abs(plan.boost) < 0.5, survey.peak <= highest { return nil }
            // In the same kind of file as the video: a QuickTime file describes the same sound in other words.
            let made = folder.appendingPathComponent("ses-\(attempt)").appendingPathExtension(file.pathExtension)
            try await write(file, with: plan, clock: clock, to: made)
            guard let after = try await Self.survey(made) else { throw Trouble.unwritable }
            (report.loudnessAfter, report.peakAfter) = (after.loudness, after.peak)
            if after.peak <= highest || attempt == 3 { return made }
            ceiling -= after.peak - highest + 0.2
        }
        return nil
    }

    private static func write(_ file: URL, with plan: VoicePlan, clock: UInt64, to target: URL) async throws {
        guard let (reader, output, channels) = try await open(file) else { throw Trouble.unreadable }
        let writer = try AVAssetWriter(outputURL: target, fileType: target.pathExtension.lowercased() == "mov" ? .mov : .mp4)
        // The track moves into the video's file, so it has to count time as that does.
        writer.movieTimeScale = CMTimeScale(clock)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SoundSurvey.rate, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: channels * 96_000])
        // Nothing here is in real time, but without this the writer is ready only now and then: ten minutes of sound took 40
        // seconds instead of 5. No sample is lost, since each waits until the input is ready.
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Trouble.unwritable }
        writer.startSession(atSourceTime: .zero)
        var at = 0
        do {
            try each(reader, output) { sample, samples in
                plan.apply(to: samples, channels: channels, at: at)
                at += samples.count / channels
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? Trouble.unwritable }
                    usleep(500)
                }
                guard input.append(sample) else { throw writer.error ?? Trouble.unwritable }
                return true
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Trouble.unwritable }
    }
}
