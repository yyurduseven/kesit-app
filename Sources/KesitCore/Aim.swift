import CoreGraphics

/// An area chosen with the arrow keys instead of a drag: the place they move, and the corner they left behind. Points are the
/// view's own, from the bottom left, and always between two of the display's pixels.
public struct Aim: Equatable, Sendable {
    public private(set) var point: CGPoint
    /// The corner that has been set. The area lies between it and `point`.
    public private(set) var corner: CGPoint?
    private let size: CGSize, scale: CGFloat
    /// A video's sides have an even number of pixels, and the area has them too: what is shown is what is recorded.
    private let isEven: Bool
    /// Which way the keys went last.
    private var wasSideways: Bool?

    public init(at point: CGPoint, in size: CGSize, scale: CGFloat, isEven: Bool = false) {
        (self.size, self.scale, self.isEven) = (size, scale, isEven)
        self.point = Geometry.snapped(point, in: size, scale: scale)
    }

    /// An area that is there already, as a drag has left it: the keys take the corner where it ended.
    public init(from corner: CGPoint, to point: CGPoint, in size: CGSize, scale: CGFloat, isEven: Bool = false) {
        self.init(at: point, in: size, scale: scale, isEven: isEven)
        self.corner = Geometry.snapped(corner, in: size, scale: scale)
        place(point)
    }

    /// By whole pixels of the display, as far as its edges. An area with even sides grows by two.
    public mutating func move(right: Int, up: Int) {
        let step = isEven && corner != nil ? 2 : 1
        func far(_ pixels: Int) -> CGFloat { CGFloat(abs(pixels) < step ? pixels * step : pixels) / scale }
        place(CGPoint(x: point.x + far(right), y: point.y + far(up)))
        if right != 0 { wasSideways = true } else if up != 0 { wasSideways = false }
    }

    private mutating func place(_ place: CGPoint) {
        point = Geometry.snapped(place, in: size, scale: scale)
        if isEven, let corner { point = Geometry.evened(point, from: corner, scale: scale) }
    }

    public enum Edge: CaseIterable, Sendable { case left, right, top, bottom }

    /// The edge of the area that the keys moved last, and will move again. Two of the four belong to the corner they hold.
    public var edge: Edge? {
        guard let corner, let wasSideways else { return nil }
        return wasSideways ? (point.x < corner.x ? .left : .right) : (point.y > corner.y ? .top : .bottom)
    }

    /// Where the pointer leads it, with both edges at once.
    public mutating func go(to place: CGPoint) {
        self.place(place)
        wasSideways = nil
    }

    /// Sets the first corner. With one there already the keys take that one and leave this: a corner set in the wrong place can
    /// be put right without starting over.
    public mutating func setCorner() {
        if let other = corner { (corner, point) = (point, other) } else { (corner, wasSideways) = (point, nil) }
    }

    public var rect: CGRect? { corner.map { Geometry.rect(from: $0, to: point) } }
}

/// Going round with ⇥ and ⇧⇥, through windows, displays or buttons.
public enum Round {
    /// `step` is 1 or -1. From none it is the first, or the last; nil when there is nothing to go through.
    public static func next(after index: Int?, by step: Int, of count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return step > 0 ? 0 : count - 1 }
        return ((index + step) % count + count) % count
    }
}
