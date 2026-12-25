@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import KesitVideo

/// Whole files, made up as ScreenCaptureKit leaves them, and what macOS reads in them afterwards.
@Suite struct FinisherTests {
    private static func file(_ ext: String = "mp4") -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("kesit-video-\(UUID().uuidString).\(ext)") }

    /// A track's stored pieces, one after the other, and when each is shown.
    private func stored(_ file: URL, _ media: AVMediaType) async throws -> (bytes: Data, times: [Double]) {
        let asset = AVURLAsset(url: file), track = try #require(try await asset.loadTracks(withMediaType: media).first), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var bytes = Data(), times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            bytes.append(try block.dataBytes())
            times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
        }
        return (bytes, times)
    }

    /// The gray of the picture shown at a moment, and when that picture began.
    private func gray(_ file: URL, at time: Double) async throws -> (Int, Double) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.zero, .zero)
        let shot = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)), data = try #require(shot.image.dataProvider?.data as Data?)
        return (Int(data[shot.image.bytesPerRow * 100 + 400]), shot.actualTime.seconds)
    }

    private func samples(_ file: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: file), track = try #require(try await asset.loadTracks(withMediaType: .audio).first), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVNumberOfChannelsKey: 1, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(output)
        reader.startReading()
        var all: [Float] = []
        while let sample = output.copyNextSampleBuffer() { if let block = CMSampleBufferGetDataBuffer(sample) { all += try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } } }
        return all
    }

    private static func speech(_ seconds: Double) -> [Float] { MadeUpVideo.sum(MadeUpVideo.voice(seconds, words: [0.9...2, 2.7...4.6], decibels: -42), MadeUpVideo.hiss(seconds, decibels: -61)) }

    /// The pictures end at 2.65 seconds, while quiet speech goes on to 5.29.
    @Test(arguments: ["mp4", "mov"]) func aMicrophonesVideo(_ ext: String) async throws {
        let file = Self.file(ext), copy = Self.file(ext)
        try await MadeUpVideo.write(file, pictures: 2.65, sound: Self.speech(5.29), type: ext == "mp4" ? .mp4 : .mov)
        try FileManager.default.copyItem(at: file, to: copy)
        let report = try await VideoFinisher.finish(file, sound: .microphone), sound = try #require(report.sound)
        #expect(report.recordedPictures < 2.7 && report.pictures == sound && abs(sound - 5.452) < 0.03, "\(report)")
        #expect(report.hasVoice == true && abs((report.loudnessAfter ?? 0) + 16) < 0.5 && (report.peakAfter ?? 0) <= -1, "\(report)")
        #expect((report.loudnessBefore ?? 0) < -38 && !report.isSilent)
        // The pictures are the same bytes at the same times; only the last one stays longer.
        let before = try await stored(copy, .video), after = try await stored(file, .video)
        #expect(before.bytes == after.bytes && before.times == after.times && after.times.count > 60)
        let asset = AVURLAsset(url: file), tracks = try await asset.load(.tracks)
        #expect(tracks.count == 2)
        for track in tracks { #expect(abs(try await track.load(.timeRange).end.seconds - sound) < 0.002) }
        let last = try await gray(copy, at: 2.64), end = try await gray(file, at: 5.44), middle = try await gray(file, at: 1.5), same = try await gray(copy, at: 1.5)
        #expect(last.0 == end.0 && middle == same, "\(last) \(end)")
        // The words are where they were: the raised sound lies on the old one.
        let old = try await samples(copy), new = try await samples(file), at = 60_000
        try #require(min(old.count, new.count) > 81_000, "\(old.count) \(new.count)")
        func likeness(_ shift: Int) -> Float { (0..<20_000).reduce(Float(0)) { $0 + old[at + $1] * new[at + $1 + shift] } }
        let best = (-200...200).max { likeness($0) < likeness($1) }
        #expect(best == 0 && abs(old.count - new.count) < 1100, "\(best ?? -999) \(old.count) \(new.count)")
        for file in [file, copy] { try? FileManager.default.removeItem(at: file) }
    }

    /// A film's recording is written in fragments, so that it opens even after a crash; at the end it has one header again.
    @Test func aFilmsRecording() async throws {
        let file = Self.file("mov")
        try await MadeUpVideo.write(file, pictures: 5.4, sound: Self.speech(5.2), type: .mov, fragments: 1)
        let before = try await stored(file, .video), report = try await VideoFinisher.finish(file, sound: .microphone), after = try await stored(file, .video)
        #expect((before.bytes == after.bytes) == true && abs((report.loudnessAfter ?? 0) + 16) < 0.5 && (report.peakAfter ?? 0) <= -1, "\(report)")
        try? FileManager.default.removeItem(at: file)
    }

    @Test func theSystemsSoundStaysAsItIs() async throws {
        let file = Self.file(), copy = Self.file()
        try await MadeUpVideo.write(file, pictures: 1.2, sound: Self.speech(3), soundStart: 0.03)
        try FileManager.default.copyItem(at: file, to: copy)
        let report = try await VideoFinisher.finish(file, sound: .system)
        #expect(report.loudnessAfter == nil && report.boost == nil && !report.isSilent && report.pictures == report.sound && report.pictures > 3, "\(report)")
        for media in [AVMediaType.audio, .video] {
            let before = try await stored(copy, media), after = try await stored(file, media)
            #expect((before.bytes == after.bytes) == true && (before.times == after.times) == true)
        }
        let old = try await samples(copy), new = try await samples(file)
        // Apple's decoder does not give the very same numbers twice, not even for one file.
        #expect(old.count == new.count && (zip(old, new).map { abs($0 - $1) }.max() ?? 1) < 0.0005, "\(zip(old, new).map { abs($0 - $1) }.max() ?? 1)")
        for file in [file, copy] { try? FileManager.default.removeItem(at: file) }
    }

    @Test func aSilentSystemSoundIsSaid() async throws {
        let file = Self.file()
        try await MadeUpVideo.write(file, pictures: 1, sound: [Float](repeating: 0, count: 96_000))
        #expect(try await VideoFinisher.finish(file, sound: .system).isSilent)
        // A single quiet sound is a sound.
        try? FileManager.default.removeItem(at: file)
        try await MadeUpVideo.write(file, pictures: 1, sound: MadeUpVideo.sum([Float](repeating: 0, count: 96_000), MadeUpVideo.voice(2, words: [1.2...1.5], decibels: -50)))
        #expect(try await !VideoFinisher.finish(file, sound: .system).isSilent)
        try? FileManager.default.removeItem(at: file)
    }

    /// When no app made a sound at all, macOS leaves the track out.
    @Test func aMissingSystemSoundIsSaidToo() async throws {
        let file = Self.file()
        try await MadeUpVideo.write(file, pictures: 1, sound: nil)
        let report = try await VideoFinisher.finish(file, sound: .system, length: 2.5)
        #expect(report.isSilent && report.sound == nil && abs(report.pictures - 2.5) < 0.001)
        try? FileManager.default.removeItem(at: file)
    }

    /// Without sound the clock on the wall says how long it was.
    @Test func withoutSoundThePicturesLastAsLongAsTheRecording() async throws {
        let file = Self.file()
        try await MadeUpVideo.write(file, pictures: 0.6, sound: nil)
        let report = try await VideoFinisher.finish(file, sound: .off, length: 4.2)
        #expect(abs(report.pictures - 4.2) < 0.001 && report.sound == nil && !report.isSilent)
        #expect(abs(try await AVURLAsset(url: file).load(.duration).seconds - 4.2) < 0.01)
        // Again, or with a shorter length, nothing more happens to it.
        let bytes = try Data(contentsOf: file)
        #expect(try await VideoFinisher.finish(file, sound: .off, length: 4.2).pictures == report.pictures)
        #expect(try await VideoFinisher.finish(file, sound: .off, length: 1).pictures == report.pictures)
        #expect(try Data(contentsOf: file) == bytes)
        try? FileManager.default.removeItem(at: file)
    }

    /// As a window that stood still came out of macOS: shown for 3 seconds, its last picture stored as over after one.
    @Test func thePicturesThemselvesLastUntilTheEnd() async throws {
        let file = Self.file()
        try await MadeUpVideo.write(file, pictures: 1, sound: nil, until: 3.1)
        let raw = try MovieFile(file), media = try #require(raw.track(.pictures)).find("mdia", "mdhd")
        try media.setField(.duration, 660)
        let shown = try Double(#require(raw.track(.pictures)).find("tkhd").field(.trackDuration)) / Double(raw.timescale)
        #expect(abs(shown - 3.1) < 0.1, "\(shown)")
        let report = try await VideoFinisher.finish(file, sound: .off, length: 3.1), after = try MovieFile(file), end = try after.end(ofPictures: true)
        #expect(abs(report.pictures - 3.1) < 0.01 && end.map { abs($0 - report.pictures) < 0.01 } == true, "\(report) \(end ?? -1)")
        // The times of the pictures add up to what the header says.
        let stays = try #require(after.track(.pictures)).find("mdia", "minf", "stbl", "stts").bytes
        let sum = (0..<Int(stays.number(4, 4))).reduce(UInt64(0)) { $0 + stays.number(8 + $1 * 8, 4) * stays.number(12 + $1 * 8, 4) }
        #expect(try sum == #require(after.track(.pictures)).find("mdia", "mdhd").field(.duration))
        #expect(try await gray(file, at: 3.05).0 == gray(file, at: 0.99).0)
        try? FileManager.default.removeItem(at: file)
    }

    /// A recording stopped after its very first picture.
    @Test func onePictureIsEnough() async throws {
        let file = Self.file()
        try await MadeUpVideo.write(file, pictures: 0.01, sound: nil)
        #expect(try MovieFile(file).hasPictures)
        #expect(try await VideoFinisher.finish(file, sound: .off, length: 0.5).pictures == 0.5)
        #expect(abs(try await gray(file, at: 0.45).0 - 40) <= 2)
        try? FileManager.default.removeItem(at: file)
    }

    @Test func aFileItCannotReadStaysAsItIs() async throws {
        let file = Self.file()
        try await MadeUpVideo.write(file, pictures: 1, sound: nil)
        let whole = try Data(contentsOf: file), broken = whole.prefix(whole.count * 3 / 4)
        for bytes in [Data(), Data("yok".utf8), Data(broken)] {
            try bytes.write(to: file)
            await #expect(throws: (any Error).self) { try await VideoFinisher.finish(file, sound: .microphone, length: 3) }
            #expect(try Data(contentsOf: file) == bytes)
        }
        try? FileManager.default.removeItem(at: file)
    }

    /// The header may also stand in front, with the pictures after it.
    @Test func aHeaderInFrontIsReplacedToo() async throws {
        let file = Self.file(), front = Self.file()
        try await MadeUpVideo.write(file, pictures: 1, sound: Self.speech(5))
        let export = try #require(AVAssetExportSession(asset: AVURLAsset(url: file), presetName: AVAssetExportPresetPassthrough))
        export.shouldOptimizeForNetworkUse = true
        try await export.export(to: front, as: .mp4)
        #expect(try MovieFile(front).places.last?.kind != "moov")
        let before = try await stored(front, .video), report = try await VideoFinisher.finish(front, sound: .microphone), after = try await stored(front, .video)
        #expect(before.bytes == after.bytes && report.pictures == report.sound && abs((report.loudnessAfter ?? 0) + 16) < 0.5, "\(report)")
        for file in [file, front] { try? FileManager.default.removeItem(at: file) }
    }
}
