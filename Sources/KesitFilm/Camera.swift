import CoreGraphics
import Foundation

/// Where the recorded picture lies in the film, and how the camera moves over it. Pure arithmetic: the editor's preview
/// and the finished film ask the same questions and get the same answers.
public struct FilmLayout: Equatable, Sendable {
    /// The film's size in pixels.
    public let canvas: CGSize
    /// The picture's place when nothing is zoomed, from the film's top left.
    public let frame: CGRect
    public let margin: CGFloat

    public init(canvas: CGSize, picture: CGSize, edit: FilmEdit) {
        self.canvas = canvas
        let shorter = min(canvas.width, canvas.height)
        margin = edit.fills ? 0 : (shorter * edit.margin).rounded()
        let room = CGSize(width: max(1, canvas.width - 2 * margin), height: max(1, canvas.height - 2 * margin))
        let across = room.width / max(1, picture.width), down = room.height / max(1, picture.height)
        let factor = edit.fills ? max(across, down) : min(across, down)
        let size = CGSize(width: picture.width * factor, height: picture.height * factor)
        frame = CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// The picture's place for a camera.
    public func frame(for camera: CameraPath.State) -> CGRect { CGRect(x: camera.left, y: camera.top, width: frame.width * camera.scale, height: frame.height * camera.scale) }

    /// The camera that is so close and looks at `focus` (0…1 in the picture), as far as the edges allow.
    public func camera(scale: Double, focus: CGPoint) -> CameraPath.State {
        func place(_ size: CGFloat, _ room: CGFloat, _ focus: Double) -> CGFloat {
            // Smaller than its room: it stays in the middle. Larger: it moves, but never shows more than its margin.
            guard size > room - 2 * margin else { return (room - size) / 2 }
            return max(room - margin - size, min(margin, room / 2 - size * focus))
        }
        return .init(scale: scale, left: place(frame.width * scale, canvas.width, focus.x), top: place(frame.height * scale, canvas.height, focus.y))
    }

    /// The focus the edges allow for one that was asked for.
    public func reachable(_ focus: CGPoint, scale: Double) -> CGPoint {
        func clamp(_ size: CGFloat, _ room: CGFloat, _ focus: Double) -> Double {
            guard size > room - 2 * margin else { return 0.5 }
            let low = (room / 2 - margin) / size
            return max(low, min(1 - low, focus))
        }
        return CGPoint(x: clamp(frame.width * scale, canvas.width, focus.x), y: clamp(frame.height * scale, canvas.height, focus.y))
    }
}

/// The camera's whole way through a film, worked out once and then looked up.
public struct CameraPath: Sendable {
    /// How close it is, and where the picture's top left corner lies in the film.
    public struct State: Equatable, Sendable {
        public var scale: Double
        public var left: Double
        public var top: Double

        public init(scale: Double, left: Double, top: Double) { (self.scale, self.left, self.top) = (scale, left, top) }
    }

    static let rate = 120.0
    /// Seconds a zoom takes to be nearly there; following the pointer is a little slower, so it never feels tied to it.
    static let zoomTime = 0.85, followTime = 1.1
    private let states: [State]

    public init(edit: FilmEdit, pointer: SmoothPointer, layout: FilmLayout, duration: Double) {
        let count = max(2, Int((duration * Self.rate).rounded(.up)) + 1), step = 1 / Self.rate
        let zooms = edit.zooms.sorted { $0.start < $1.start }
        // The picture's place itself is pulled by springs without overshoot. All three go at the same pace, so every place
        // on the way is a mixture of places that were asked for: what is true of those (no gap at an edge, never more than
        // the margin) stays true in between, without a limit it could bump into.
        let rest = layout.camera(scale: 1, focus: CGPoint(x: 0.5, y: 0.5))
        var scale = Spring(rest.scale), left = Spring(rest.left), top = Spring(rest.top)
        var aim = CGPoint(x: 0.5, y: 0.5), current: UUID?, next = 0
        var states: [State] = []
        states.reserveCapacity(count)
        for index in 0..<count {
            let time = Double(index) * step
            while next < zooms.count, zooms[next].end <= time { next += 1 }
            let zoom = next < zooms.count && zooms[next].start <= time ? zooms[next] : nil
            let target = zoom?.scale ?? 1
            if let zoom {
                let place = zoom.x.flatMap { x in zoom.y.map { CGPoint(x: x, y: $0) } }
                // The zoom aims at where the pointer will be when it arrives.
                let seen = place ?? pointer.position(at: min(duration, time + (current == zoom.id ? 0.15 : Self.zoomTime * 0.8)))
                if current != zoom.id || place != nil {
                    aim = layout.reachable(seen, scale: target)
                } else {
                    aim = layout.reachable(Self.followed(aim, seen, layout: layout, scale: target), scale: target)
                }
            } else if edit.fills {
                let seen = pointer.position(at: min(duration, time + 0.15))
                aim = layout.reachable(index == 0 ? seen : Self.followed(aim, seen, layout: layout, scale: 1), scale: 1)
            } else {
                aim = CGPoint(x: 0.5, y: 0.5)
            }
            current = zoom?.id
            let place = layout.camera(scale: target, focus: aim)
            if index == 0 {
                // The film begins where it belongs, not on its way there.
                (scale, left, top) = (Spring(place.scale), Spring(place.left), Spring(place.top))
            }
            states.append(State(scale: scale.value, left: left.value, top: top.value))
            let pace = zoom != nil && abs(scale.value - target) < 0.03 * target ? Self.followTime : Self.zoomTime
            scale.pull(to: place.scale, time: pace, step: step)
            left.pull(to: place.left, time: pace, step: step)
            top.pull(to: place.top, time: pace, step: step)
        }
        self.states = Self.eased(states)
    }

    /// A spring starts with its full force at once. Spread over the tenth of a second around it, the start is as soft as
    /// the end.
    private static func eased(_ states: [State]) -> [State] {
        let sigma = 0.075 * rate, reach = Int((2.6 * sigma).rounded(.up)), weights = (-reach...reach).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }, sum = weights.reduce(0, +)
        return states.indices.map { index in
            var state = State(scale: 0, left: 0, top: 0)
            for (offset, weight) in weights.enumerated() {
                let near = states[max(0, min(states.count - 1, index + offset - reach))], part = weight / sum
                state.scale += near.scale * part
                state.left += near.left * part
                state.top += near.top * part
            }
            return state
        }
    }

    public func state(at time: Double) -> State {
        let place = max(0, min(Double(states.count - 1), time * Self.rate)), index = min(states.count - 2, Int(place)), t = place - Double(index)
        let a = states[index], b = states[index + 1]
        return State(scale: a.scale + (b.scale - a.scale) * t, left: a.left + (b.left - a.left) * t, top: a.top + (b.top - a.top) * t)
    }

    /// The camera rests while the pointer moves within the middle of the picture, and goes along only when it leaves.
    private static func followed(_ aim: CGPoint, _ pointer: CGPoint, layout: FilmLayout, scale: Double) -> CGPoint {
        func follow(_ aim: Double, _ pointer: Double, _ seen: Double) -> Double {
            let calm = 0.22 * seen
            return pointer > aim + calm ? pointer - calm : pointer < aim - calm ? pointer + calm : aim
        }
        // How much of the picture the film shows, 0…1.
        let wide = min(1, layout.canvas.width / (layout.frame.width * scale)), high = min(1, layout.canvas.height / (layout.frame.height * scale))
        let inside = CGPoint(x: max(0, min(1, pointer.x)), y: max(0, min(1, pointer.y)))
        return CGPoint(x: follow(aim.x, inside.x, wide), y: follow(aim.y, inside.y, high))
    }

    /// A critically damped spring, stepped exactly, so it can't overshoot or shake.
    struct Spring {
        private(set) var value: Double
        private var speed = 0.0

        init(_ value: Double) { self.value = value }

        mutating func pull(to target: Double, time: Double, step: Double) {
            // After `time` seconds 97 % of the way is done.
            let force = 5.4 / time, away = value - target, push = speed + force * away, fade = exp(-force * step)
            value = target + (away + push * step) * fade
            speed = (speed - force * push * step) * fade
        }
    }
}

/// The pointer in one picture of the film.
public struct PointerState: Equatable, Sendable {
    /// Its tip, 0…1 in the recorded picture.
    public var x: Double
    public var y: Double
    public var shape: PointerTrack.Shape
    /// 1, and a little less while the button is down.
    public var press: Double
    public var opacity: Double
}

/// A film's picture at any moment, as numbers: the only thing the renderer needs besides the recorded picture.
public struct FilmPlan: Sendable {
    public let edit: FilmEdit
    public let layout: FilmLayout
    public let duration: Double
    /// The recorded picture's width in points of its screen, by which the pointer's size is told.
    public let pointWidth: Double
    private let track: PointerTrack
    private let pointer: SmoothPointer
    private let camera: CameraPath
    private let rests: PointerRests?

    /// `picture`: the recorded picture's size in pixels; `scale`: its pixels per point.
    public init(edit: FilmEdit, track: PointerTrack, picture: CGSize, scale: Double = 2, duration: Double, canvas: CGSize? = nil) {
        (self.edit, self.track, self.duration, pointWidth) = (edit, track, duration, picture.width / max(scale, 0.1))
        layout = FilmLayout(canvas: canvas ?? edit.format.size, picture: picture, edit: edit)
        pointer = SmoothPointer(track, duration: duration, amount: edit.smoothing)
        camera = CameraPath(edit: edit, pointer: pointer, layout: layout, duration: duration)
        rests = edit.hidesStillPointer && !edit.hidesPointer ? PointerRests(track) : nil
    }

    public func camera(at time: Double) -> CameraPath.State { camera.state(at: time) }
    public func frame(at time: Double) -> CGRect { layout.frame(for: camera.state(at: time)) }

    /// Which place of the recorded picture, 0…1, is seen at a point of the film.
    public func place(seenAt point: CGPoint, time: Double) -> CGPoint {
        let frame = frame(at: time)
        return CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    public func pointer(at time: Double) -> PointerState? {
        guard !edit.hidesPointer, !track.samples.isEmpty else { return nil }
        let place = pointer.position(at: time)
        // It fades out where it leaves the picture instead of sticking to the edge.
        let out = max(0, -place.x, place.x - 1, -place.y, place.y - 1), opacity = max(0, 1 - out / 0.02) * (rests?.opacity(at: time) ?? 1)
        guard opacity > 0 else { return nil }
        return PointerState(x: place.x, y: place.y, shape: track.shape(at: time), press: press(at: time), opacity: opacity)
    }

    /// The pointer gives a little when it clicks, and comes back softly.
    private func press(at time: Double) -> Double {
        var least = 1.0
        for click in track.clicks where time > click.time - 0.08 && time < click.end + 0.3 {
            let down = min(1, max(0, (time - click.time + 0.08) / 0.1)), up = max(0, 1 - max(0, time - max(click.end, click.time + 0.06)) / 0.22)
            func soft(_ t: Double) -> Double { t * t * (3 - 2 * t) }
            least = min(least, 1 - 0.2 * soft(down) * soft(up))
        }
        return least
    }
}
