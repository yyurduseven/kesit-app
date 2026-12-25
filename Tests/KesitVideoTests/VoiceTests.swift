import Foundation
import Testing
@testable import KesitVideo

/// How loud things are, and by how much they rise. Sounds in memory only.
@Suite struct VoiceTests {
    private func survey(_ mono: [Float], channels: Int = 2) -> SoundSurvey {
        var survey = SoundSurvey(channels: channels)
        // In uneven pieces, as a file gives them.
        var at = 0
        while at < mono.count {
            let size = min(7001, mono.count - at)
            mono[at..<(at + size)].flatMap { [Float](repeating: $0, count: channels) }.withUnsafeBufferPointer { survey.add($0) }
            at += size
        }
        survey.finish()
        return survey
    }

    private func raised(_ mono: [Float], _ plan: VoicePlan) -> [Float] {
        var out = mono, at = 0
        while at < out.count {
            let size = min(5003, out.count - at)
            out.withUnsafeMutableBufferPointer { plan.apply(to: UnsafeMutableBufferPointer(rebasing: $0[at..<(at + size)]), channels: 1, at: at) }
            at += size
        }
        return out
    }

    private func level(_ samples: ArraySlice<Float>) -> Double { 10 * log10(max(1e-20, samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count))) }

    /// The standard's own example: a tone of 997 Hz at full scale in one channel is -3.01 LUFS.
    @Test func measuresLoudnessAsTheStandardSays() {
        let tone = (0..<96_000).map { Float(sin(2 * .pi * 997 * Double($0) / 48_000)) }
        #expect(abs(survey(tone, channels: 1).loudness! + 3.01) < 0.05)
        #expect(abs(survey(tone, channels: 2).loudness! - 0) < 0.05)
        // Ten seconds of near silence after it don't count, but for the blocks that lie half in it (ffmpeg says -3.3 too).
        #expect(abs(survey(tone + MadeUpVideo.hiss(10, decibels: -80), channels: 1).loudness! + 3.35) < 0.05)
    }

    /// A tone at a quarter of the rate whose samples all miss the top: 3 dB lower than the wave is.
    @Test func findsPeaksBetweenTheSamples() {
        let tone = (0..<48_000).map { Float(0.5 * sin(.pi / 2 * Double($0) + .pi / 4)) }
        #expect(abs(20 * log10(Double(tone.max()!)) + 9.03) < 0.01)
        #expect(abs(survey(tone).peak + 6.02) < 0.2)
    }

    /// Speech as quiet as a laptop's microphone records it: -42 LUFS, over a hiss at -61 dB.
    @Test func quietSpeechComesUpAndTheHissDoesNot() throws {
        let words = [0.8...1.9, 2.6...3.8, 5.5...7.0]
        let quiet = MadeUpVideo.sum(MadeUpVideo.voice(8, words: words, decibels: -42), MadeUpVideo.hiss(8, decibels: -61)), before = survey(quiet)
        #expect(abs(before.loudness! + 41) < 3, "\(before.loudness!)")
        let plan = try #require(VoicePlan(before, ceiling: -1.5)), loud = raised(quiet, plan), after = survey(loud)
        #expect(plan.hasVoice && plan.boost > 20)
        #expect(abs(after.loudness! + 16) < 0.3, "\(after.loudness!)")
        #expect(after.peak <= -1.4, "\(after.peak)")
        // In the long pause: a good deal less than the speech rose, and still quiet.
        let pause = Int(4.7 * MadeUpVideo.rate)..<Int(5.1 * MadeUpVideo.rate)
        #expect(level(loud[pause]) < -47 && level(loud[pause]) - level(quiet[pause]) < plan.boost - 10, "\(level(loud[pause]))")
        // The word's hissing first sound rises with the word.
        let begin = Int(5.505 * MadeUpVideo.rate)..<Int(5.57 * MadeUpVideo.rate)
        #expect(abs(level(loud[begin]) - level(quiet[begin]) - plan.boost) < 1.5, "\(level(loud[begin]) - level(quiet[begin])) \(plan.boost)")
    }

    /// Three seconds of speech in a minute: the hiss must not decide how loud the speech gets.
    @Test func aFewWordsInALongSilence() throws {
        let words = [10.0...11.5, 40.0...42.0]
        let quiet = MadeUpVideo.sum(MadeUpVideo.voice(60, words: words, decibels: -44), MadeUpVideo.hiss(60, decibels: -62))
        let plan = try #require(VoicePlan(survey(quiet), ceiling: -1.5)), loud = raised(quiet, plan)
        let spoken = survey(Array(loud[Int(40 * MadeUpVideo.rate)..<Int(42 * MadeUpVideo.rate)])).loudness!
        // The standard counts the edges of the few words too, so their middle is a little louder.
        #expect(plan.hasVoice && abs(spoken + 15) < 1.5, "\(spoken)")
        #expect(level(loud[Int(20 * MadeUpVideo.rate)..<Int(30 * MadeUpVideo.rate)]) < -47)
    }

    @Test(arguments: [-75.0, -61, -50, -35]) func hissAloneStaysQuiet(_ decibels: Double) throws {
        let hiss = MadeUpVideo.hiss(6, decibels: decibels), plan = try #require(VoicePlan(survey(hiss), ceiling: -1.5))
        #expect(!plan.hasVoice && plan.boost >= 0 && plan.boost <= 12)
        let after = level(raised(hiss, plan)[...])
        #expect(after <= max(-48, decibels + 0.1), "\(after)")
    }

    /// Somebody types and says nothing: the keys don't become the speech.
    @Test func keysAreNotAVoice() throws {
        let typing = MadeUpVideo.sum(MadeUpVideo.keys(8, every: 0.17, decibels: -25), MadeUpVideo.hiss(8, decibels: -61)), plan = try #require(VoicePlan(survey(typing), ceiling: -1.5))
        #expect(!plan.hasVoice && plan.boost <= 12, "\(plan.boost)")
    }

    /// Tones at a pitch a voice could have, `begin` to `end` in seconds.
    private func hum(_ seconds: Double, _ hertz: Double, decibels: Double, begin: Double = 0, end: Double = .infinity, fading: Double = 0) -> [Float] {
        var hum = [Float](repeating: 0, count: Int(seconds * MadeUpVideo.rate))
        for index in hum.indices {
            let time = Double(index) / MadeUpVideo.rate, turn = 2 * Double.pi * hertz * time
            guard time >= begin, time < end else { continue }
            for tone in 1...6 { hum[index] += Float(sin(turn * Double(tone)) / Double(tone) * pow(10, decibels / 20) * exp(-(time - begin) * fading)) }
        }
        return hum
    }

    /// What repeats itself like a voice but keeps its pitch: a fan from the start or later, a telephone's buzz, a signal.
    @Test func humsAndSignalsAreNotAVoice() throws {
        let sounds = [
            ("fan", hum(6, 120, decibels: -54)), ("sonradan fan", hum(12, 120, decibels: -50, begin: 4)), ("titreşim", hum(8, 150, decibels: -50, begin: 3, end: 3.6)),
            ("bip", hum(8, 330, decibels: -35, begin: 3, end: 3.4)), ("çan", hum(8, 220, decibels: -30, begin: 3, end: 5, fading: 3)),
        ]
        for (name, sound) in sounds {
            let whole = MadeUpVideo.sum(sound, MadeUpVideo.hiss(Double(sound.count) / MadeUpVideo.rate, decibels: -62)), plan = try #require(VoicePlan(survey(whole), ceiling: -1.5))
            #expect(!plan.hasVoice && plan.boost <= 12, "\(name): \(plan.boost)")
        }
        // Somebody speaks while the fan runs: that is speech.
        let both = MadeUpVideo.sum(hum(8, 120, decibels: -58, begin: 2), MadeUpVideo.voice(8, words: [0.8...1.8, 3...4.4, 5...6.6], decibels: -38), MadeUpVideo.hiss(8, decibels: -62))
        let plan = try #require(VoicePlan(survey(both), ceiling: -1.5))
        #expect(plan.hasVoice && abs(survey(raised(both, plan)).loudness! + 16) < 0.5, "\(plan.hasVoice) \(plan.boost)")
    }

    /// Should something still be taken for speech, the hiss stays bearable.
    @Test func theHissHasALimit() throws {
        let faint = MadeUpVideo.sum(MadeUpVideo.voice(20, words: [5...5.8], decibels: -52), MadeUpVideo.hiss(20, decibels: -60)), plan = try #require(VoicePlan(survey(faint), ceiling: -1.5))
        #expect(level(raised(faint, plan)[Int(10 * MadeUpVideo.rate)..<Int(18 * MadeUpVideo.rate)]) < -40)
    }

    @Test func aLoudVoiceComesDown() throws {
        let loud = MadeUpVideo.sum(MadeUpVideo.voice(6, words: [0.3...2.5, 3...5.6], decibels: -9), MadeUpVideo.hiss(6, decibels: -60)), plan = try #require(VoicePlan(survey(loud), ceiling: -1.5))
        let after = survey(raised(loud, plan))
        #expect(plan.boost < 0 && abs(after.loudness! + 16) < 0.3 && after.peak < -1.4)
    }

    /// A clap much louder than the speech: held down, and the speech after it is as loud as before.
    @Test func aPeakIsHeldDown() throws {
        var sound = MadeUpVideo.sum(MadeUpVideo.voice(8, words: [0.5...3, 4.2...7], decibels: -40), MadeUpVideo.hiss(8, decibels: -62))
        for index in 0..<960 { sound[Int(3.6 * MadeUpVideo.rate) + index] += Float(sin(Double(index)) * exp(-Double(index) / 200) * 0.7) }
        let plan = try #require(VoicePlan(survey(sound), ceiling: -1.5)), after = survey(raised(sound, plan))
        #expect(after.peak <= -1.4 && after.peak > -2.5, "\(after.peak)")
        #expect(abs(after.loudness! + 16) < 1, "\(after.loudness!)")
    }

    @Test func nothingToHear() {
        #expect(VoicePlan(survey([Float](repeating: 0, count: 48_000)), ceiling: -1.5) == nil)
        #expect(survey([Float](repeating: 0, count: 48_000)).loudness == nil)
        #expect(VoicePlan(SoundSurvey(channels: 2), ceiling: -1.5) == nil)
        // Shorter than one block of the standard's.
        #expect(VoicePlan(survey(MadeUpVideo.hiss(0.05, decibels: -40)), ceiling: -1.5) != nil)
    }
}
