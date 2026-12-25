import CoreGraphics
import Foundation

/// Where the pointer was while the film was recorded, and where it clicked. Never which key was pressed: nothing here has
/// a place for one.
public struct PointerTrack: Codable, Equatable, Sendable {
    public enum Shape: String, Codable, Sendable { case arrow, hand, text }

    public struct Sample: Codable, Equatable, Sendable {
        /// Seconds from the film's first picture.
        public var time: Double
        /// In the recorded picture: 0…1 from its top left. Outside that when the pointer left the area.
        public var x: Double
        public var y: Double
        public var shape: Shape

        public init(time: Double, x: Double, y: Double, shape: Shape = .arrow) {
            (self.time, self.x, self.y, self.shape) = (time, x, y, shape)
        }
    }

    public struct Click: Codable, Equatable, Sendable {
        public var time: Double
        public var x: Double
        public var y: Double
        /// When the button came up again; a drag lasts long.
        public var end: Double

        public init(time: Double, x: Double, y: Double, end: Double? = nil) {
            (self.time, self.x, self.y, self.end) = (time, x, y, end ?? time + 0.1)
        }

        public var isInside: Bool { (0...1).contains(x) && (0...1).contains(y) }
    }

    public var samples: [Sample]
    public var clicks: [Click]

    public init(samples: [Sample] = [], clicks: [Click] = []) {
        self.samples = samples
        self.clicks = clicks
    }

    /// The raw position at a time: between two samples if they are close, resting at the earlier one if the pointer stood
    /// still in between (a standing pointer sends nothing).
    public func position(at time: Double) -> CGPoint? {
        guard let first = samples.first else { return nil }
        guard time > first.time else { return CGPoint(x: first.x, y: first.y) }
        let index = lastIndex(at: time), sample = samples[index]
        guard index + 1 < samples.count else { return CGPoint(x: sample.x, y: sample.y) }
        let next = samples[index + 1], gap = next.time - sample.time
        // After a pause the movement begins just before the next sample.
        let start = max(sample.time, next.time - 0.05), t = gap <= 0 ? 1 : max(0, min(1, (time - start) / (next.time - start)))
        return CGPoint(x: sample.x + (next.x - sample.x) * t, y: sample.y + (next.y - sample.y) * t)
    }

    public func shape(at time: Double) -> Shape { samples.isEmpty ? .arrow : samples[lastIndex(at: time)].shape }

    private func lastIndex(at time: Double) -> Int {
        var low = 0, high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }
}

/// The times the pointer rests where it has just clicked. Whoever clicked now looks at what it did, and the pointer often
/// lies on exactly that; so it fades there, and is back before it moves again.
public struct PointerRests: Sendable {
    /// Still for this long after the click before it begins to fade, and how long the fading takes.
    static let patience = 0.35, fading = 0.35
    /// The film knows when it will move: it is back so long before, so no movement begins unseen.
    static let returning = 0.25, ahead = 0.1
    /// Between two quick clicks it stays; going and coming back within a second and a half would be a flicker.
    static let shortest = 1.5
    /// A hand on the mouse is never quite still: as a part of the picture.
    static let tremble = 0.004

    /// From the end of a click to the next movement or click; endless if none follows.
    let spans: [ClosedRange<Double>]

    public init(_ track: PointerTrack) {
        spans = track.clicks.sorted { $0.time < $1.time }.compactMap { click in
            guard let place = track.position(at: click.end) else { return nil }
            let moves = track.samples.first { $0.time > click.end && hypot($0.x - place.x, $0.y - place.y) > Self.tremble }?.time ?? .infinity
            let next = track.clicks.map(\.time).filter { $0 > click.time }.min() ?? .infinity
            let end = min(moves, next)
            return end - click.end >= Self.shortest ? click.end...end : nil
        }
    }

    /// 1: there; 0: gone.
    public func opacity(at time: Double) -> Double {
        guard let span = spans.last(where: { $0.contains(time) }) else { return 1 }
        func soft(_ t: Double) -> Double { let t = max(0, min(1, t)); return t * t * (3 - 2 * t) }
        let gone = soft((time - span.lowerBound - Self.patience) / Self.fading)
        let back = span.upperBound.isFinite ? soft((time - (span.upperBound - Self.ahead - Self.returning)) / Self.returning) : 0
        return max(1 - gone, back)
    }
}

/// The pointer's way made calm: the trembling and the corners of a hand's movement go, but every click still lands where
/// it was.
public struct SmoothPointer: Sendable {
    public static let rate = 120.0
    private let points: [CGPoint]

    /// `amount`: 0 leaves the way as it was, 1 is the calmest.
    public init(_ track: PointerTrack, duration: Double, amount: Double) {
        let count = max(2, Int((duration * Self.rate).rounded(.up)) + 1)
        let raw = (0..<count).map { track.position(at: Double($0) / Self.rate) ?? CGPoint(x: 0.5, y: 0.5) }
        let sigma = 0.02 + 0.11 * max(0, min(1, amount))
        guard amount > 0, !track.samples.isEmpty else {
            points = raw
            return
        }
        let calm = Self.blurred(raw, sigma: sigma * Self.rate)
        // Near a click the calm way gives way to the real one, and does so slowly enough not to be seen.
        var hold = [Double](repeating: 0, count: count)
        let reach = 2.6 * sigma + 0.06
        for click in track.clicks {
            let low = max(0, Int((click.time - reach) * Self.rate)), high = min(count - 1, Int((click.end + reach) * Self.rate))
            guard low <= high else { continue }
            for index in low...high {
                let time = Double(index) / Self.rate, away = time < click.time ? click.time - time : max(0, time - click.end)
                let near = 1 - min(1, away / reach)
                hold[index] = max(hold[index], near * near * (3 - 2 * near))
            }
        }
        points = zip(zip(calm, raw), hold).map { pair, hold in
            CGPoint(x: pair.0.x + (pair.1.x - pair.0.x) * hold, y: pair.0.y + (pair.1.y - pair.0.y) * hold)
        }
    }

    public func position(at time: Double) -> CGPoint {
        let place = max(0, min(Double(points.count - 1), time * Self.rate)), index = min(points.count - 2, Int(place)), t = place - Double(index)
        let a = points[index], b = points[index + 1]
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    /// A Gaussian over time; the ends keep their value.
    private static func blurred(_ points: [CGPoint], sigma: Double) -> [CGPoint] {
        let reach = max(1, Int((3 * sigma).rounded(.up)))
        let weights = (-reach...reach).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }, sum = weights.reduce(0, +)
        return points.indices.map { index in
            var x = 0.0, y = 0.0
            for (offset, weight) in weights.enumerated() {
                let point = points[max(0, min(points.count - 1, index + offset - reach))]
                x += point.x * weight
                y += point.y * weight
            }
            return CGPoint(x: x / sum, y: y / sum)
        }
    }
}
