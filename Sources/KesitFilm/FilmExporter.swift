@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import Metal
import VideoToolbox

/// Writes the finished film: every picture of it is worked out for its own moment, so none is missing and none comes
/// twice unless the screen stood still.
public final class FilmExporter: @unchecked Sendable {
    public struct Report: Sendable {
        public let frames: Int
        /// How long the film is, and how long writing it took, in seconds.
        public let length: Double
        public let took: Double
    }

    public enum Trouble: Error, LocalizedError {
        case noVideo, stopped, failed(String)
        public var errorDescription: String? {
            switch self {
            case .noVideo: T.noVideo
            case .stopped: T.stopped
            case let .failed(why): why
            }
        }
    }

    private let project: FilmProject
    private let edit: FilmEdit
    private let needsSound: Bool
    private let lock = NSLock()
    private var isStopped = false

    /// `needsSound`: the film gets a silent sound track if the recording has none.
    public init(project: FilmProject, edit: FilmEdit, needsSound: Bool = false) { (self.project, self.edit, self.needsSound) = (project, edit, needsSound) }

    public func stop() { lock.withLock { isStopped = true } }
    private var stopped: Bool { lock.withLock { isStopped } }

    /// The file appears at `target` only when it is whole.
    public func export(to target: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Report {
        let asset = AVURLAsset(url: project.video)
        guard let video = try? await asset.loadTracks(withMediaType: .video).first, let duration = try? await asset.load(.duration).seconds, duration > 0,
              let size = try? await video.load(.naturalSize) else { throw Trouble.noVideo }
        let sound = try? await asset.loadTracks(withMediaType: .audio).first
        // In a folder of its own on the same disk: AVAssetWriter sometimes leaves a hidden second copy beside its file
        // when it has put the index in front, and that goes with the folder.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let unfinished = folder.appendingPathComponent("film.mp4")
        let report = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Report, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(with: Result { try self.write(asset, video, sound, size: size, duration: duration, to: unfinished, progress: progress) })
            }
        }
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: unfinished)
        } else {
            try FileManager.default.moveItem(at: unfinished, to: target)
        }
        return report
    }

    private static let scale: CMTimeScale = 60_000

    private func write(_ asset: AVURLAsset, _ video: AVAssetTrack, _ sound: AVAssetTrack?, size: CGSize, duration: Double, to file: URL, progress: @Sendable (Double) -> Void) throws -> Report {
        let began = ContinuousClock.now
        let format = edit.format, kept = edit.kept(of: duration), count = edit.frameCount(of: duration)
        // On the recording's own grid of pictures, so that both beat in time.
        let first = (kept.lowerBound * 60).rounded() / 60, step = CMTimeValue(Int(Self.scale) / format.rate)
        let start = CMTime(value: CMTimeValue((first * Double(Self.scale)).rounded()), timescale: Self.scale)
        let end = CMTimeAdd(start, CMTime(value: step * CMTimeValue(count), timescale: Self.scale))
        let plan = FilmPlan(edit: edit, track: project.track(), picture: size, scale: project.info().scale, duration: duration)
        let renderer = try FilmRenderer(folder: project.folder)

        // Reading begins a little earlier: the picture seen at the start may have come before it.
        let reader = try AVAssetReader(asset: asset), early = CMTime(seconds: max(0, first - 1.5), preferredTimescale: Self.scale)
        reader.timeRange = CMTimeRange(start: early, end: CMTimeAdd(end, CMTime(value: 1, timescale: 10)))
        let pictures = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        pictures.alwaysCopiesSampleData = false
        reader.add(pictures)
        guard reader.startReading() else { throw reader.error ?? Trouble.noVideo }

        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(format))
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: format.width, kCVPixelBufferHeightKey as String: format.height,
            kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        writer.add(input)
        var soundWriter: SoundWriter?
        if sound != nil || needsSound {
            soundWriter = try SoundWriter(asset: asset, track: sound, range: CMTimeRange(start: start, end: end))
            writer.add(soundWriter!.input)
        }
        guard writer.startWriting() else { throw writer.error ?? Trouble.failed(T.notOpened) }
        writer.startSession(atSourceTime: start)
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? Trouble.failed(T.notOpened) }
        // The writer wants sound and pictures by turns, so each is fed by itself.
        let sounding = DispatchGroup(), shared = Shared(writer)
        if let soundWriter { DispatchQueue.global(qos: .userInitiated).async(group: sounding) { soundWriter.write { self.stopped || shared.value.status != .writing } } }

        /// A recorded picture as the chip sees it.
        final class Recorded {
            let time: Double
            let buffer: CVPixelBuffer
            let texture: CVMetalTexture
            init(_ time: Double, _ buffer: CVPixelBuffer, _ texture: CVMetalTexture) { (self.time, self.buffer, self.texture) = (time, buffer, texture) }
        }
        func next() throws -> Recorded? {
            while let sample = pictures.copyNextSampleBuffer() {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                return Recorded(CMSampleBufferGetPresentationTimeStamp(sample).seconds, buffer, try renderer.texture(for: buffer))
            }
            if reader.status == .failed { throw reader.error ?? Trouble.noVideo }
            return nil
        }
        struct Drawn {
            let commands: any MTLCommandBuffer
            let buffer: CVPixelBuffer
            let time: CMTime
            /// Kept until the chip is done.
            let used: [AnyObject]
        }
        var drawn: [Drawn] = [], current = try next(), coming = try next()
        guard current != nil else { throw Trouble.noVideo }
        func finishOldest() throws {
            let oldest = drawn.removeFirst()
            oldest.commands.waitUntilCompleted()
            if let error = oldest.commands.error { throw error }
            var waited = 0
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, !stopped, waited < 40_000 else { throw stopped ? Trouble.stopped : writer.error ?? Trouble.failed(T.notWritten) }
                usleep(500)
                waited += 1
            }
            guard adaptor.append(oldest.buffer, withPresentationTime: oldest.time) else { throw writer.error ?? Trouble.failed(T.notWritten) }
        }
        do {
            for index in 0..<count {
                if stopped { throw Trouble.stopped }
                try autoreleasepool {
                    let time = CMTimeAdd(start, CMTime(value: step * CMTimeValue(index), timescale: Self.scale)), seconds = time.seconds
                    // The nearest one of 60 a second. The recorded ones come a hair early or late; taking the last one before
                    // each moment would show some twice and drop others.
                    while let ahead = coming, ahead.time <= seconds + 0.5 / 60 { (current, coming) = (ahead, try next()) }
                    var made: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made, let commands = renderer.queue.makeCommandBuffer(), let current else {
                        throw FilmRenderer.Trouble.noTexture
                    }
                    Self.tag(buffer)
                    let target = try renderer.texture(for: buffer)
                    renderer.draw(plan, at: seconds, picture: CVMetalTextureGetTexture(current.texture), to: CVMetalTextureGetTexture(target)!, with: commands)
                    commands.commit()
                    drawn.append(Drawn(commands: commands, buffer: buffer, time: time, used: [current, target]))
                    // Three at a time: one is read, one drawn, one written.
                    if drawn.count >= 3 { try finishOldest() }
                    if index % 15 == 0 { progress(Double(index) / Double(count)) }
                }
            }
            while !drawn.isEmpty { try finishOldest() }
        } catch {
            stop()
            sounding.wait()
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        sounding.wait()
        reader.cancelReading()
        writer.endSession(atSourceTime: end)
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        guard finished.wait(timeout: .now() + 120) == .success, writer.status == .completed else { throw writer.error ?? Trouble.failed(T.endNotWritten) }
        progress(1)
        return Report(frames: count, length: Double(count) / Double(format.rate), took: began.duration(to: .now) / .seconds(1))
    }

    static func videoSettings(_ format: FilmFormat) -> [String: Any] {
        [
            AVVideoCodecKey: format.codec == .h264 ? AVVideoCodecType.h264 : .hevc, AVVideoWidthKey: format.width, AVVideoHeightKey: format.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: format.bitRate, AVVideoExpectedSourceFrameRateKey: format.rate, AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoProfileLevelKey: format.codec == .h264 ? AVVideoProfileLevelH264HighAutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel as String,
            ],
        ]
    }

    /// The colors as they are: without this the writer would convert them once more.
    static func tag(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
}

/// Something of AVFoundation's that two threads use, each in its own safe way.
struct Shared<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// The recording's sound, cut to the film, or silence.
private final class SoundWriter: @unchecked Sendable {
    let input: AVAssetWriterInput
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private let range: CMTimeRange

    static let rate = 48_000.0

    init(asset: AVURLAsset, track: AVAssetTrack?, range: CMTimeRange) throws {
        self.range = range
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
        input.expectsMediaDataInRealTime = false
        guard let track else { return }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        (self.reader, self.output) = (reader, output)
    }

    /// Runs until the sound is written, or `isOver` says there is no use in going on.
    func write(isOver: () -> Bool) {
        defer { input.markAsFinished() }
        func append(_ sample: CMSampleBuffer) -> Bool {
            while !input.isReadyForMoreMediaData {
                if isOver() { return false }
                usleep(1000)
            }
            return input.append(sample)
        }
        if let reader, let output {
            guard reader.startReading() else { return }
            while let sample = output.copyNextSampleBuffer() { if !append(sample) { return reader.cancelReading() } }
            return
        }
        let piece = 4800, total = Int((range.duration.seconds * Self.rate).rounded())
        var at = 0
        while at < total {
            let count = min(piece, total - at)
            guard let sample = Self.silence(count, at: CMTimeAdd(range.start, CMTime(value: CMTimeValue(at), timescale: CMTimeScale(Self.rate)))), append(sample) else { return }
            at += count
        }
    }

    private static func silence(_ count: Int, at time: CMTime) -> CMSampleBuffer? {
        var description = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                      mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: count * 4,
                                           flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let format, let block else { return nil }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: count * 4)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count, presentationTimeStamp: time,
                                                             packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }
}
