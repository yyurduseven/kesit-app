import CoreGraphics
import CoreText

/// Marks put on a picture with the keys: where one begins, and how the arrows move it and change its size. All of it in the
/// picture's own pixels, and never off the picture.
extension Renderer {
    /// The smallest side the keys leave a mark, well over what counts as a slip of the hand (`Mark.isEmpty`).
    private var least: CGFloat { 8 * scale }
    private var size: CGSize { CGSize(width: image.width, height: image.height) }

    /// A tool's mark in the middle of the picture, large enough to be seen and small enough to be moved; the arrow's tip is in
    /// the middle itself. None for the pen, whose line only a hand can draw, or for a text, which is typed first.
    public func middle(_ tool: Tool, seed: UInt64) -> Mark? {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        func area(_ width: CGFloat, _ height: CGFloat) -> CGRect {
            let width = max(min(width * scale, size.width * 0.6), least).rounded(), height = max(min(height * scale, size.height * 0.6), least).rounded()
            return CGRect(x: (middle.x - width / 2).rounded(), y: (middle.y - height / 2).rounded(), width: width, height: height)
        }
        switch tool {
        case .arrow:
            let reach = max(min(64 * scale, size.width * 0.35, size.height * 0.35), least)
            return .arrow(from: CGPoint(x: middle.x - reach, y: middle.y + reach), to: middle)
        case .box: return .box(area(160, 90))
        case .highlight: return .highlight(area(180, 26))
        case .blur: return .blur(area(180, 40), seed: seed)
        case .pen, .text: return nil
        }
    }

    /// Where a text typed with the keys begins, so that a few words of it stand in the middle.
    public var middleOfText: CGPoint { CGPoint(x: max(0, size.width / 2 - 60 * scale), y: size.height / 2) }

    /// What a mark covers, without the width of its lines.
    public func frame(of mark: Mark) -> CGRect {
        switch mark {
        case let .arrow(from, to): return Geometry.rect(from: from, to: to)
        case let .box(rect), let .highlight(rect), let .blur(rect, _): return rect
        case let .pen(points):
            guard let first = points.first else { return .zero }
            return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        case let .text(text, origin):
            let lines = lines(of: text, from: origin.x), width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
            return CGRect(x: origin.x, y: origin.y, width: min(CGFloat(width), size.width - origin.x), height: CGFloat(lines.count) * Self.lineHeight(scale: scale))
        }
    }

    /// Moved, as far as the picture's edges.
    public func moved(_ mark: Mark, by way: CGVector) -> Mark {
        let frame = frame(of: mark)
        let dx = min(max(way.dx, min(-frame.minX, 0)), max(size.width - frame.maxX, 0)), dy = min(max(way.dy, min(-frame.minY, 0)), max(size.height - frame.maxY, 0))
        func moved(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + dx, y: point.y + dy) }
        switch mark {
        case let .arrow(from, to): return .arrow(from: moved(from), to: moved(to))
        case let .box(rect): return .box(rect.offsetBy(dx: dx, dy: dy))
        case let .highlight(rect): return .highlight(rect.offsetBy(dx: dx, dy: dy))
        case let .blur(rect, seed): return .blur(rect.offsetBy(dx: dx, dy: dy), seed: seed)
        case let .pen(points): return .pen(points.map(moved))
        case let .text(text, origin):
            var place = moved(origin)
            // Lines are broken by their width in the size they are typed in, which is a little more than what is drawn. Right at
            // the picture's edge a word would jump to a line of its own.
            let count = lines(of: text, from: origin.x).count
            while place.x > origin.x, lines(of: text, from: place.x).count > count { place.x = max(origin.x, place.x - scale) }
            return .text(text, at: fitted(place, for: text))
        }
    }

    /// Larger or smaller: the lower right corner goes, the upper left one stays. An arrow keeps its tip on what it points to and
    /// swings its tail. A text and a pen's line have the size they have.
    public func resized(_ mark: Mark, by way: CGVector) -> Mark {
        func resized(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: rect.minY, width: max(min(rect.width + way.dx, size.width - rect.minX), min(least, rect.width)),
                   height: max(min(rect.height + way.dy, size.height - rect.minY), min(least, rect.height)))
        }
        switch mark {
        case let .arrow(from, to):
            let tail = CGPoint(x: min(max(from.x + way.dx, 0), size.width), y: min(max(from.y + way.dy, 0), size.height))
            return hypot(tail.x - to.x, tail.y - to.y) < least ? mark : .arrow(from: tail, to: to)
        case let .box(rect): return .box(resized(rect))
        case let .highlight(rect): return .highlight(resized(rect))
        case let .blur(rect, seed): return .blur(resized(rect), seed: seed)
        case .pen, .text: return mark
        }
    }
}
