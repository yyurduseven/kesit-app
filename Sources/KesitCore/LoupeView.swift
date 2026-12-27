import CoreGraphics

/// What the magnifier shows of a picture: a square of its pixels around a place between four of them, where a cut would go.
/// Picture coordinates are whole pixels from the top left; the square's own are pixels of the picture too, from its bottom left,
/// so that a layer has only to be told how large one of them is.
public struct LoupeView: Equatable, Sendable {
    /// Pixels from edge to edge, as many on one side of the cut as on the other.
    public static let cells = 16

    /// Where the cut goes: so many pixels of the picture lie to the left of it and above it.
    public let x: Int, y: Int
    private let width: Int, height: Int

    /// `point` is in the view that shows the whole picture, from its bottom left.
    public init(at point: CGPoint, viewSize: CGSize, imageWidth: Int, imageHeight: Int) {
        (width, height) = (imageWidth, imageHeight)
        x = viewSize.width > 0 ? min(max(Int((point.x * CGFloat(imageWidth) / viewSize.width).rounded()), 0), imageWidth) : 0
        y = viewSize.height > 0 ? min(max(Int(((viewSize.height - point.y) * CGFloat(imageHeight) / viewSize.height).rounded()), 0), imageHeight) : 0
    }

    /// The part of the picture that is seen, in its pixels. At the picture's edge it is less than the whole square.
    public var seen: CGRect {
        let half = Self.cells / 2
        return CGRect(x: x - half, y: y - half, width: Self.cells, height: Self.cells).intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// The same as parts of the picture's sides, from its bottom left, as a layer wants it.
    public var unitRect: CGRect {
        guard width > 0, height > 0 else { return .zero }
        let seen = seen, (w, h) = (CGFloat(width), CGFloat(height))
        return CGRect(x: seen.minX / w, y: 1 - seen.maxY / h, width: seen.width / w, height: seen.height / h)
    }

    /// Where a part of the picture lies in the square; what is outside of it is cut off.
    public func place(_ pixels: CGRect) -> CGRect {
        let half = CGFloat(Self.cells / 2), whole = CGRect(x: 0, y: 0, width: Self.cells, height: Self.cells)
        let part = CGRect(x: pixels.minX - CGFloat(x) + half, y: half + CGFloat(y) - pixels.maxY, width: pixels.width, height: pixels.height).intersection(whole)
        return part.isNull ? .zero : part
    }
}
