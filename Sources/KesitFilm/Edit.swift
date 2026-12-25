import CoreGraphics
import Foundation

/// One soft zoom: when it begins and ends, how close it comes, and where it looks.
public struct Zoom: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Seconds in the recording.
    public var start: Double
    public var end: Double
    public var scale: Double
    /// Where it looks, 0…1 from the picture's top left. Nil follows the pointer.
    public var x: Double?
    public var y: Double?

    public static let scales = 1.2...4.0
    public static let shortest = 0.6

    public init(id: UUID = UUID(), start: Double, end: Double, scale: Double = 2, x: Double? = nil, y: Double? = nil) {
        (self.id, self.start, self.end, self.scale, self.x, self.y) = (id, start, end, scale, x, y)
    }

    public var followsPointer: Bool { x == nil || y == nil }
}

public struct FilmColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double, green: Double, blue: Double
    public init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }
}

public enum Backdrop: Codable, Equatable, Sendable {
    case color(FilmColor)
    /// From the top left to the bottom right.
    case gradient(FilmColor, FilmColor)
    /// A picture's file, copied next to the recording.
    case picture(String)
}

/// The shape and size of the finished film.
public struct FilmFormat: Codable, Equatable, Hashable, Sendable {
    public enum Codec: String, Codable, Sendable { case h264, hevc }

    public var width: Int
    public var height: Int
    public var rate: Int
    public var codec: Codec

    public init(width: Int, height: Int, rate: Int = 60, codec: Codec = .h264) { (self.width, self.height, self.rate, self.codec) = (width, height, rate, codec) }

    public var size: CGSize { CGSize(width: width, height: height) }

    /// Bits per second: enough for sharp letters, about what YouTube asks for uploads and Apple for previews.
    public var bitRate: Int {
        let base = Double(width * height) / Double(1920 * 1080)
        // Twice the pictures need about half as much again, since they resemble each other more.
        let motion = rate > 30 ? 1.5 : 1.0
        return Int(12_000_000 * pow(base, 0.95) * motion * (codec == .hevc ? 0.75 : 1))
    }
}

/// What the editor changes. Saved beside the recording after every change.
public struct FilmEdit: Codable, Equatable, Sendable {
    public var zooms: [Zoom] = []
    public var trimStart = 0.0
    /// Nil: to the end.
    public var trimEnd: Double?
    public var backdrop = Backdrop.gradient(FilmColor(0.36, 0.29, 0.85), FilmColor(0.93, 0.45, 0.55))
    /// The empty space around the picture, as a part of the film's shorter side.
    public var margin = 0.07
    /// Corner radius, as a part of the film's shorter side.
    public var corner = 0.018
    /// 0…1.
    public var shadow = 0.6
    /// Times the size it had on screen.
    public var pointerSize = 1.6
    public var smoothing = 0.6
    public var hidesPointer = false
    /// Fades the pointer while it rests after a click (PointerRests).
    public var hidesStillPointer = true
    /// Fills the film from edge to edge and follows the pointer, instead of showing the whole picture.
    public var fills = false
    public var format = FilmFormat(width: 1920, height: 1080)

    public init() {}

    /// The part that is kept, never shorter than a tenth of a second.
    public func kept(of duration: Double) -> ClosedRange<Double> {
        let start = max(0, min(trimStart, duration - 0.1)), end = min(duration, max(trimEnd ?? duration, start + 0.1))
        return max(0, start)...max(end, 0.1)
    }

    /// The pictures of the finished film: exactly as many as its length holds at its rate.
    public func frameCount(of duration: Double) -> Int {
        let kept = kept(of: duration)
        return max(1, Int(((kept.upperBound - kept.lowerBound) * Double(format.rate)).rounded()))
    }
}

extension FilmEdit {
    /// What an older version didn't save yet keeps its usual value: a film made with it opens with all its changes.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) throws { value = try saved.decodeIfPresent(Value.self, forKey: key) ?? value }
        try read(.zooms, into: &zooms)
        try read(.trimStart, into: &trimStart)
        trimEnd = try saved.decodeIfPresent(Double.self, forKey: .trimEnd)
        try read(.backdrop, into: &backdrop)
        try read(.margin, into: &margin)
        try read(.corner, into: &corner)
        try read(.shadow, into: &shadow)
        try read(.pointerSize, into: &pointerSize)
        try read(.smoothing, into: &smoothing)
        try read(.hidesPointer, into: &hidesPointer)
        try read(.hidesStillPointer, into: &hidesStillPointer)
        try read(.fills, into: &fills)
        try read(.format, into: &format)
    }
}

public enum AutoZoom {
    /// Time before the click, so the camera has arrived when it happens, and after the last one, to see what it did.
    static let before = 0.8, after = 1.7
    /// Clicks closer than this share a zoom; going out and in again between them would be restless.
    static let joined = 4.0

    /// A zoom on every group of clicks. Clicks outside the picture don't count.
    public static func zooms(for clicks: [PointerTrack.Click], duration: Double, scale: Double = 2) -> [Zoom] {
        var zooms: [Zoom] = [], last = -Double.infinity
        for click in clicks.filter({ $0.isInside && $0.time < duration }).sorted(by: { $0.time < $1.time }) {
            let end = min(duration, click.end + after)
            if click.time - last < joined, !zooms.isEmpty {
                zooms[zooms.count - 1].end = max(zooms[zooms.count - 1].end, end)
            } else {
                zooms.append(Zoom(start: max(0, max(click.time - before, zooms.last?.end ?? 0)), end: end, scale: scale))
            }
            last = click.end
        }
        return zooms.filter { $0.end - $0.start >= Zoom.shortest }
    }
}

extension Array where Element == Zoom {
    /// Moves or resizes one zoom without letting it leave the film, run over its neighbors or become too short.
    public mutating func place(_ id: UUID, start: Double, end: Double, duration: Double) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        let old = self[index], others = filter { $0.id != id }, middle = (old.start + old.end) / 2
        let low = others.filter { ($0.start + $0.end) / 2 < middle }.map(\.end).max() ?? 0
        let high = others.filter { ($0.start + $0.end) / 2 > middle }.map(\.start).min() ?? duration
        let length = end - start, oldLength = old.end - old.start
        if abs(length - oldLength) < 1e-6 {
            // Moved: it keeps its length and stops at the neighbor.
            let place = Swift.max(low, Swift.min(start, high - length))
            (self[index].start, self[index].end) = (place, place + length)
        } else if start != old.start {
            self[index].start = Swift.max(low, Swift.min(start, old.end - Zoom.shortest))
        } else {
            self[index].end = Swift.min(high, Swift.max(end, old.start + Zoom.shortest))
        }
    }

    /// Room for a new zoom at a time; nil if another one is there or too close.
    public func space(at time: Double, length: Double = 2.5, duration: Double) -> ClosedRange<Double>? {
        guard !contains(where: { $0.start <= time && time <= $0.end }) else { return nil }
        let low = map(\.end).filter { $0 <= time }.max() ?? 0, high = map(\.start).filter { $0 >= time }.min() ?? duration
        guard high - low >= Zoom.shortest else { return nil }
        let start = Swift.max(low, Swift.min(time - length / 3, high - length))
        return start...Swift.min(high, start + length)
    }
}
