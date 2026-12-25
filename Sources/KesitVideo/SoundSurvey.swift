import Accelerate

/// What one pass over a sound finds: how loud it is to the ear, how high its peaks go, and where somebody speaks. The
/// measures are the broadcasters' (ITU-R BS.1770): loudness in LUFS, peaks between the samples too, in dBTP.
public struct SoundSurvey {
    public static let rate = 48_000
    /// Samples in a piece of 10 ms, and in a tick of 1 ms.
    static let piece = 480, tick = 48
    static let ticksInPiece = piece / tick

    public let channels: Int
    /// For each 10 ms: the power the ear hears, all channels together.
    private(set) var power: [Double] = []
    /// For each 1 ms: the highest peak.
    private(set) var peaks: [Float] = []
    /// For each 10 ms: how much the sound repeats itself at a voice's pitch, 0…1.
    private(set) var pitch: [Float] = []
    /// For each 10 ms: how often it does so a second, in Hz; 0 where it doesn't at all.
    private(set) var tone: [Float] = []
    /// Samples of each channel seen so far.
    public private(set) var count = 0

    private var waiting: [[Float]]
    private var ears: [vDSP.Biquad<Double>]
    private var tails: [[Float]]
    private var voice = PitchFinder()
    private var isOver = false

    public init(channels: Int) {
        self.channels = channels
        waiting = Array(repeating: [], count: channels)
        // The head's effect, then the ear's weakness for low tones; the standard's own numbers for 48 kHz.
        let weights = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585, 1, -2, 1, -1.99004745483398, 0.99007225036621]
        ears = (0..<channels).map { _ in vDSP.Biquad(coefficients: weights, channelCount: 1, sectionCount: 2, ofType: Double.self)! }
        tails = Array(repeating: [Float](repeating: 0, count: Self.between[0].count), count: channels)
    }

    /// `samples`: one of each channel by turns.
    public mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        let frames = samples.count / channels
        guard frames > 0, let base = samples.baseAddress else { return }
        for channel in 0..<channels {
            waiting[channel].append(contentsOf: [Float](unsafeUninitializedCapacity: frames) { room, made in
                vDSP_mmov(base + channel, room.baseAddress!, 1, vDSP_Length(frames), vDSP_Length(channels), 1)
                made = frames
            })
        }
        count += frames
        // A second at a time: moving what is left to the front costs little then.
        if waiting[0].count >= Self.rate { work() }
    }

    /// The last piece is filled up with silence.
    public mutating func finish() {
        guard !isOver else { return }
        isOver = true
        let missing = (Self.piece - waiting[0].count % Self.piece) % Self.piece
        for channel in 0..<channels { waiting[channel].append(contentsOf: repeatElement(0, count: missing)) }
        work()
        (pitch, tone) = (voice.aligned(power.count) { $0.likeness }, voice.aligned(power.count) { $0.hertz })
    }

    private mutating func work() {
        let pieces = waiting[0].count / Self.piece, size = pieces * Self.piece
        guard pieces > 0 else { return }
        var heard = [Double](repeating: 0, count: pieces), highest = [Float](repeating: 0, count: size / Self.tick), middle = [Float](repeating: 0, count: size)
        for channel in 0..<channels {
            let part = Array(waiting[channel][0..<size])
            waiting[channel].removeFirst(size)
            let weighted = ears[channel].apply(input: vDSP.floatToDouble(part))
            weighted.withUnsafeBufferPointer { all in
                for index in 0..<pieces {
                    var mean = 0.0
                    vDSP_measqvD(all.baseAddress! + index * Self.piece, 1, &mean, vDSP_Length(Self.piece))
                    heard[index] += mean
                }
            }
            // The curve between two samples can go higher than both: three more points between them show it.
            let long = tails[channel] + part
            tails[channel] = Array(long.suffix(Self.between[0].count))
            for points in Self.between {
                // One value fewer than there would be room for, so as many as the piece has samples.
                let curve = vDSP.convolve(long, withKernel: points)
                curve.withUnsafeBufferPointer { all in
                    for index in highest.indices {
                        var top: Float = 0
                        vDSP_maxmgv(all.baseAddress! + index * Self.tick, 1, &top, vDSP_Length(Self.tick))
                        highest[index] = max(highest[index], top)
                    }
                }
            }
            vDSP.add(middle, vDSP.multiply(1 / Float(channels), part), result: &middle)
        }
        power += heard
        peaks += highest
        voice.add(middle)
    }

    /// For each of four places between two samples, the weights of the 16 samples around it.
    private static let between: [[Float]] = (0..<4).map { step in
        let taps = 16, shift = Double(step) / 4
        let weights = (0..<taps).map { index -> Double in
            // Seven samples before the place and eight after it.
            let x = Double(index - 7) - shift, window = 0.5 + 0.5 * cos(.pi * x / 8.5)
            return (x == 0 ? 1 : sin(.pi * x) / (.pi * x)) * window * window
        }
        let sum = weights.reduce(0, +)
        return weights.map { Float($0 / sum) }
    }

    // MARK: What it says

    static func decibels(_ power: Double) -> Double { power > 0 ? 10 * log10(power) : -200 }
    static func lufs(_ power: Double) -> Double { -0.691 + decibels(power) }
    static func power(lufs: Double) -> Double { pow(10, (lufs + 0.691) / 10) }

    /// The highest peak of all, in dBTP.
    public var peak: Double { 20 * log10(max(1e-10, Double(peaks.max() ?? 0))) }

    /// The loudness of the whole sound as the standard has it: pauses don't count. Nil when all of it is a pause.
    public var loudness: Double? { Self.loudness(power) }

    static func loudness(_ power: [Double], over floor: Double = -70, where counts: (Int) -> Bool = { _ in true }) -> Double? {
        // Blocks of 0.4 seconds, one every 0.1.
        let size = min(40, power.count), step = 10
        guard size > 0 else { return nil }
        var sums = [0.0]
        sums.reserveCapacity(power.count + 1)
        for value in power { sums.append(sums.last! + value) }
        let blocks = stride(from: 0, through: power.count - size, by: step).compactMap { at -> Double? in
            let mean = (sums[at + size] - sums[at]) / Double(size)
            return lufs(mean) > floor && counts(at + size / 2) ? mean : nil
        }
        guard !blocks.isEmpty else { return nil }
        let gate = blocks.reduce(0, +) / Double(blocks.count) / 10, loud = blocks.filter { $0 > gate }
        return loud.isEmpty ? nil : lufs(loud.reduce(0, +) / Double(loud.count))
    }
}

/// Says for each 10 ms how much a sound repeats itself 70 to 400 times a second, as a voice does and a hiss, a keyboard
/// or a click does not.
private struct PitchFinder {
    /// It looks at 8000 samples a second: a sixth of them.
    private static let sixth = 6, frame = 320, shortest = 20, longest = 114, hop = 80
    private static let low: [Float] = {
        let taps = 60, cut = 900.0 / 48_000
        let weights = (0..<taps).map { index -> Double in
            let x = Double(index) - Double(taps - 1) / 2
            return 2 * cut * sin(2 * .pi * cut * x) / (2 * .pi * cut * x) * (0.54 - 0.46 * cos(2 * .pi * Double(index) / Double(taps - 1)))
        }
        let sum = weights.reduce(0, +)
        return weights.map { Float($0 / sum) }
    }()

    private var tail = [Float](repeating: 0, count: PitchFinder.low.count - PitchFinder.sixth)
    private var recent = [Float](repeating: 0, count: PitchFinder.frame + PitchFinder.longest + 1)
    /// Rumble below a voice also repeats itself.
    private var high: vDSP.Biquad<Float>
    private var found: [(likeness: Float, hertz: Float)] = []

    init() {
        let w = 2 * Double.pi * 75 / 8000, alpha = sin(w) / 2.0.squareRoot(), a = 1 + alpha, c = cos(w)
        let section = [(1 + c) / 2 / a, -(1 + c) / a, (1 + c) / 2 / a, -2 * c / a, (1 - alpha) / a]
        high = vDSP.Biquad(coefficients: section + section, channelCount: 1, sectionCount: 2, ofType: Float.self)!
    }

    /// A whole number of pieces.
    mutating func add(_ samples: [Float]) {
        let long = tail + samples
        tail = Array(long.suffix(tail.count))
        let few = high.apply(input: vDSP.downsample(long, decimationFactor: Self.sixth, filter: Self.low))
        let all = recent + few, frame = Self.frame, lags = Self.longest + 2
        recent = Array(all.suffix(recent.count))
        var products = [Float](repeating: 0, count: lags)
        var squares = [0.0]
        squares.reserveCapacity(all.count + 1)
        for value in all { squares.append(squares.last! + Double(value) * Double(value)) }
        all.withUnsafeBufferPointer { all in
            for step in 1...(few.count / Self.hop) {
                let at = step * Self.hop, own = squares[at + frame] - squares[at]
                guard own > 1e-12 else {
                    found.append((0, 0))
                    continue
                }
                vDSP_conv(all.baseAddress! + at, 1, all.baseAddress! + at, 1, &products, 1, vDSP_Length(lags), vDSP_Length(frame))
                func likeness(_ lag: Int) -> Double { Double(products[lag]) / (own * max(1e-12, squares[at + lag + frame] - squares[at + lag])).squareRoot() }
                var tops: [(height: Double, lag: Double)] = [], before = likeness(Self.shortest - 1), here = likeness(Self.shortest)
                for lag in Self.shortest...Self.longest {
                    let after = likeness(lag + 1)
                    if here >= before, here >= after {
                        // Between the whole steps, where a curve through the three has its top: a step is 2% of a voice's pitch.
                        let bend = before - 2 * here + after
                        tops.append((here, Double(lag) + (bend < 0 ? (before - after) / (2 * bend) : 0)))
                    }
                    (before, here) = (here, after)
                }
                // What repeats itself once also does so after twice and three times as long: the first of the high tops is it.
                let best = tops.lazy.map(\.height).max() ?? 0, place = tops.first { $0.height > best * 0.9 }?.lag ?? 0
                found.append((Float(min(1, best)), place > 0 ? Float(8000 / place) : 0))
            }
        }
    }

    /// A value is about the 54 ms before its end; the middle of them is where it belongs.
    func aligned(_ count: Int, _ value: ((likeness: Float, hertz: Float)) -> Float) -> [Float] {
        let early = 3, kept = found.dropFirst(early).prefix(count).map(value)
        return kept + [Float](repeating: 0, count: max(0, count - kept.count))
    }
}
