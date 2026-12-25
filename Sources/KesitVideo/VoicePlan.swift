import Accelerate

/// How much louder a microphone's sound has to be at each moment. The speech comes to the loudness people are used to;
/// the hiss between the sentences does not come up with it, and a recording in which nobody speaks rises only a little.
/// A Mac's microphone in a quiet room: speech at -42 LUFS, hiss at -58. Raised together, the hiss would be plainly heard.
public struct VoicePlan: Sendable {
    /// Where the speech goes, in LUFS.
    public static let target = -16.0
    /// No louder than this, in LUFS, does the plan make a hiss, as far as the deepest pause allows.
    static let quiet = -48.0
    /// Pauses rise at most this much less than the speech; more would sound cut out.
    static let deepest = 15.0
    /// The most a recording without speech is raised.
    static let mostWithoutVoice = 12.0
    static let mostWithVoice = 40.0
    /// Whatever was taken for speech: the hiss never gets louder than this, in LUFS.
    static let loudestHiss = -40.0

    public let hasVoice: Bool
    /// What the speech is raised by, in dB; without any, everything.
    public let boost: Double
    /// Of the speech, before, in LUFS; without any, of the hiss.
    public let before: Double
    /// The gain at every ms and one more at the end; between them it runs straight.
    let gains: [Float]

    /// Nil when there is nothing to hear at all. `ceiling`: the highest peak allowed, in dBTP.
    public init?(_ survey: SoundSurvey, ceiling: Double) {
        let power = survey.power, count = power.count
        guard count > 0 else { return nil }
        // Over 0.1 second, so that one wave of a low voice doesn't count as a dip.
        let level = Self.smoothed(power, reach: 5).map(SoundSurvey.lufs), audible = level.filter { $0 > -100 }.sorted()
        guard !audible.isEmpty else { return nil }

        // Speech: at a voice's pitch that moves, clearly above the quietest tenth, for at least 50 ms. A key or a click is over
        // sooner; a fan, a telephone's buzz or a signal keeps its pitch.
        let floor = audible[audible.count / 10], short = Self.smoothed(power, reach: 2).map(SoundSurvey.lufs)
        let voiced = Self.moving(Self.runs(of: (0..<count).map { survey.pitch[$0] > 0.6 && short[$0] > floor + 6 }, atLeast: 5), survey.tone)
        // The sounds without a pitch at the beginning and the end of a word belong to it.
        let speech = voiced.lazy.filter { $0 }.count >= 30 ? Self.spread(voiced, before: 25, after: 35) : [Bool](repeating: false, count: count)
        let pauses = (0..<count).filter { !speech[$0] && level[$0] > -100 }.map { level[$0] }.sorted()
        // Without a pause of 0.3 seconds the quietest tenth has to do.
        let hiss = pauses.count >= 30 ? pauses[pauses.count / 2] : floor

        guard speech.contains(true), let spoken = SoundSurvey.loudness(power, over: max(-70, hiss + 6), where: { speech[$0] }) else {
            hasVoice = false
            before = hiss
            boost = min(Self.mostWithoutVoice, max(0, Self.quiet - hiss))
            gains = Self.limited([Double](repeating: boost, count: count), survey.peaks, ceiling)
            return
        }
        hasVoice = true
        before = spoken
        // Around a word it is open only while there is more than the hiss, or the hiss would swell up after each one. Laughter
        // or a clap lasts longer than a key and may be loud too.
        let loud = Self.runs(of: level.map { $0 > hiss + 10 }, atLeast: 20), open = (0..<count).map { voiced[$0] || loud[$0] || speech[$0] && short[$0] > hiss + 3 }
        // The limit and the pauses change the loudness a little; what is missing is added in a few rounds.
        let most = min(Self.mostWithVoice, max(0, Self.loudestHiss + Self.deepest - hiss))
        var raise = min(most, Self.target - spoken), made: [Float] = []
        for round in 1...4 {
            let depth = min(Self.deepest, max(0, hiss + raise - Self.quiet))
            made = Self.limited(Self.paused(open, by: depth).map { raise - $0 }, survey.peaks, ceiling)
            guard round < 4, let now = SoundSurvey.loudness(Self.raised(power, by: made)), abs(Self.target - now) > 0.1 else { break }
            raise = min(most, Self.target - spoken + 6, raise + Self.target - now)
        }
        boost = raise
        gains = made
    }

    /// Changes the samples that begin `at` samples into the sound, one of each channel by turns.
    func apply(to samples: UnsafeMutableBufferPointer<Float>, channels: Int, at: Int) {
        guard let base = samples.baseAddress else { return }
        let tick = SoundSurvey.tick, frames = samples.count / channels
        var done = 0
        while done < frames {
            let place = at + done, index = place / tick, into = place % tick, size = min(tick - into, frames - done)
            let from = gains[min(index, gains.count - 1)], to = gains[min(index + 1, gains.count - 1)], step = (to - from) / Float(tick)
            for channel in 0..<channels {
                var start = from + step * Float(into), slope = step
                vDSP_vrampmul(base + done * channels + channel, channels, &start, &slope, base + done * channels + channel, channels, vDSP_Length(size))
            }
            done += size
        }
    }

    // MARK: Steps

    /// The mean of each value and `reach` ones on both sides.
    private static func smoothed(_ values: [Double], reach: Int) -> [Double] {
        var sums = [0.0]
        sums.reserveCapacity(values.count + 1)
        for value in values { sums.append(sums.last! + value) }
        return values.indices.map { index in
            let from = max(0, index - reach), to = min(values.count, index + reach + 1)
            return max(0, sums[to] - sums[from]) / Double(to - from)
        }
    }

    /// Only the runs that are long enough stay.
    private static func runs(of flags: [Bool], atLeast least: Int) -> [Bool] {
        var kept = flags, begin = 0
        for index in 0...flags.count where index == flags.count || !flags[index] {
            if index - begin < least { for place in begin..<index { kept[place] = false } }
            begin = index + 1
        }
        return kept
    }

    /// Only the runs whose pitch moves stay. A voice never holds one for long: within a tenth of a second it moves by more than
    /// one part in a hundred, within a second by a good deal more. Runs shorter than that say nothing either way.
    private static func moving(_ flags: [Bool], _ tone: [Float]) -> [Bool] {
        var kept = flags, begin = 0
        for index in 0...flags.count where index == flags.count || !flags[index] {
            let length = index - begin
            if length >= 10 {
                let tones = tone[begin..<index].sorted(), spread = tones[length * 9 / 10] / max(1, tones[length / 10])
                if spread < (length >= 100 ? 1.04 : 1.01) { for place in begin..<index { kept[place] = false } }
            }
            begin = index + 1
        }
        return kept
    }

    private static func spread(_ flags: [Bool], before: Int, after: Int) -> [Bool] {
        var wide = flags
        for index in flags.indices where flags[index] && !(index > 0 && flags[index - 1]) { for place in max(0, index - before)..<index { wide[place] = true } }
        for index in flags.indices where flags[index] && !(index + 1 < flags.count && flags[index + 1]) { for place in index..<min(flags.count, index + after + 1) { wide[place] = true } }
        return wide
    }

    /// How much less each moment rises: nothing where it is open, `depth` in the pauses. It opens over 80 ms, before the
    /// word, and closes over 200 after it.
    private static func paused(_ open: [Bool], by depth: Double) -> [Double] {
        var less = open.map { $0 ? 0 : depth }
        for index in less.indices.dropFirst() { less[index] = min(less[index], less[index - 1] + depth / 20) }
        for index in less.indices.dropLast().reversed() { less[index] = min(less[index], less[index + 1] + depth / 8) }
        return less
    }

    /// From dB for each 10 ms to a gain for each ms, held down where a peak would pass the ceiling: 5 ms before the peak
    /// it is down, and it comes back over a tenth of a second or so.
    private static func limited(_ decibels: [Double], _ peaks: [Float], _ ceiling: Double) -> [Float] {
        let ticks = SoundSurvey.ticksInPiece, count = peaks.count, top = Float(pow(10, ceiling / 20)), ahead = 5
        // At the middle of each piece its own value.
        var wanted = (0...count).map { tick -> Float in
            let place = max(0, Double(tick) / Double(ticks) - 0.5), low = min(decibels.count - 1, Int(place)), high = min(decibels.count - 1, low + 1)
            return Float(pow(10, (decibels[low] + (decibels[high] - decibels[low]) * (place - Double(low))) / 20))
        }
        guard zip(wanted, peaks).contains(where: { $0 * $1 > top * 0.98 }) else { return wanted }
        // How far down, 1 for not at all: the value at a tick covers the ms on both sides, and one more for the filter's delay.
        var down = (0...count).map { tick -> Float in
            let highest = peaks[max(0, tick - 2)..<min(count, tick + 2)].max() ?? 0, near = wanted[max(0, tick - 2)...min(count, tick + 2)].max() ?? 0
            return min(1, top / max(1e-9, highest * near))
        }
        // The lowest within 5 ms either way, back up slowly, then a mean over the same width: it never passes what is allowed.
        let need = down
        for tick in 0...count { down[tick] = need[max(0, tick - ahead)...min(count, tick + ahead)].min() ?? 1 }
        for tick in stride(from: 1, through: count, by: 1) { down[tick] = min(down[tick], down[tick - 1] * 1.01) }
        let held = down
        for tick in 0...count {
            let around = held[max(0, tick - ahead)...min(count, tick + ahead)]
            wanted[tick] *= around.reduce(0, +) / Float(around.count)
        }
        return wanted
    }

    /// The power each 10 ms would have.
    private static func raised(_ power: [Double], by gains: [Float]) -> [Double] {
        let ticks = SoundSurvey.ticksInPiece
        return power.indices.map { index in
            let mean = gains[(index * ticks)..<((index + 1) * ticks)].reduce(0) { $0 + Double($1) * Double($1) } / Double(ticks)
            return power[index] * mean
        }
    }
}
