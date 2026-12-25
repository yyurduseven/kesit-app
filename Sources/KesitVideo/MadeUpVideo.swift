@preconcurrency import AVFoundation
import Foundation

/// Sounds and videos for the checks, made here: nothing is recorded and nothing is played.
public enum MadeUpVideo {
    public static let rate = 48_000.0

    /// The same noise in every run.
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            var x = state
            x ^= x >> 33
            x = x &* 0xFF51AFD7ED558CCD
            return x ^ x >> 33
        }
    }

    public static func hiss(_ seconds: Double, decibels: Double, seed: UInt64 = 1) -> [Float] {
        var dice = Dice(state: seed)
        let size = pow(10, decibels / 20) * 3.0.squareRoot()
        return (0..<Int(seconds * rate)).map { _ in Float(Double.random(in: -1...1, using: &dice) * size) }
    }

    /// Something like speech: pulses at a pitch that moves, through two resonances, in syllables of a fifth of a second, with
    /// a hissing sound before each word. `words`: when each begins and ends.
    static func voice(_ seconds: Double, words: [ClosedRange<Double>], decibels: Double) -> [Float] {
        let count = Int(seconds * rate)
        var out = [Double](repeating: 0, count: count), phase = 0.0, dice = Dice(state: 9)
        var a = (0.0, 0.0), b = (0.0, 0.0)
        func resonance(_ x: Double, _ hertz: Double, _ width: Double, _ past: inout (Double, Double)) -> Double {
            let r = exp(-.pi * width / rate), y = x + 2 * r * cos(2 * .pi * hertz / rate) * past.0 - r * r * past.1
            past = (y, past.0)
            return y
        }
        for index in 0..<count {
            let time = Double(index) / rate
            guard let word = words.first(where: { $0.contains(time) }) else { continue }
            let into = time - word.lowerBound
            if into < 0.08 {
                out[index] = Double.random(in: -1...1, using: &dice) * 1.5
                continue
            }
            let pitch = 125 + 20 * sin(2 * .pi * 0.7 * time), syllable = abs(sin(.pi * into / 0.2))
            phase += pitch / rate
            var pulse = 0.0
            if phase >= 1 { phase -= 1; pulse = 1 }
            out[index] = (resonance(pulse, 600, 90, &a) + 0.5 * resonance(pulse, 1500, 140, &b)) * syllable
        }
        let active = out.filter { $0 != 0 }, mean = active.reduce(0) { $0 + $1 * $1 } / Double(max(1, active.count)), gain = pow(10, decibels / 20) / max(1e-9, mean.squareRoot())
        return out.map { Float($0 * gain) }
    }

    /// Short knocks as of keys, each a burst that is over in 15 ms.
    static func keys(_ seconds: Double, every: Double, decibels: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int(seconds * rate)), dice = Dice(state: 4)
        for place in stride(from: 0.3, to: seconds - 0.1, by: every) {
            for index in 0..<720 { out[Int(place * rate) + index] = Float(Double.random(in: -1...1, using: &dice) * exp(-Double(index) / 150) * pow(10, decibels / 20)) }
        }
        return out
    }

    public static func sum(_ sounds: [Float]...) -> [Float] { sounds.dropFirst().reduce(sounds[0]) { sum, next in zip(sum, next).map(+) } }

    /// A video as ScreenCaptureKit leaves it: pictures only until the screen stands still, stored out of order, at uneven
    /// times; the sound, the same in both channels, begins a little later and goes on to the end.
    public static func write(_ file: URL, pictures: Double, sound: [Float]?, soundStart: Double = 0.162083, type: AVFileType = .mp4, fragments: Double? = nil, until: Double? = nil) async throws {
        let size = (width: 320, height: 200), writer = try AVAssetWriter(outputURL: file, fileType: type)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: true, AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = 600
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        var sounds: AVAssetWriterInput?
        if sound != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            sounds = input
        }
        writer.movieTimeScale = 48_000
        if let fragments { writer.movieFragmentInterval = CMTime(seconds: fragments, preferredTimescale: 600) }
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
        // Both by turns, as the writer wants them.
        var index = 0, time = 0.0, sent = 0
        while time < pictures || sent < (sound?.count ?? 0) {
            if time < pictures, input.isReadyForMoreMediaData {
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
                CVPixelBufferLockBaseAddress(made!, [])
                // The gray says which picture it is.
                memset(CVPixelBufferGetBaseAddress(made!), Int32(40 + index * 3 % 200), CVPixelBufferGetDataSize(made!))
                CVPixelBufferUnlockBaseAddress(made!, [])
                guard adaptor.append(made!, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600)) else { throw writer.error! }
                index += 1
                time += index % 3 == 0 ? 0.045 : 0.0333
                if time >= pictures { input.markAsFinished() }
            }
            if let sound, let sounds, sent < sound.count, sounds.isReadyForMoreMediaData {
                let count = min(4800, sound.count - sent)
                guard sounds.append(sample(Array(sound[sent..<(sent + count)]), at: soundStart + Double(sent) / rate)) else { throw writer.error! }
                sent += count
                if sent == sound.count { sounds.markAsFinished() }
            }
            try await Task.sleep(for: .microseconds(200))
        }
        if let until { writer.endSession(atSourceTime: CMTime(seconds: until, preferredTimescale: 48_000)) }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error! }
    }

    private static func sample(_ mono: [Float], at time: Double) -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                      mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        let both = mono.flatMap { [$0, $0] }
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: both.count * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: both.count * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        _ = both.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: both.count * 4) }
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: mono.count, presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 48_000), packetDescriptions: nil, sampleBufferOut: &sample)
        return sample!
    }
}
