import CoreGraphics

/// The drawing tools, in the toolbar's order (keys 1 to 6).
public enum Tool: Int, CaseIterable, Sendable {
    case arrow, box, pen, text, highlight, blur
}

/// One thing drawn on a capture. Positions are image pixels from the top left.
public enum Mark: Equatable, Sendable {
    case arrow(from: CGPoint, to: CGPoint)
    case box(CGRect)
    case pen([CGPoint])
    case text(String, at: CGPoint)
    case highlight(CGRect)
    /// `seed` drives the noise that keeps the hidden text from being worked out from the blur.
    case blur(CGRect, seed: UInt64)

    /// Too small to be meant: a click with a dragging tool, or text left empty.
    public func isEmpty(scale: CGFloat) -> Bool {
        let least = 4 * scale
        switch self {
        case let .arrow(from, to): return hypot(to.x - from.x, to.y - from.y) < least
        case let .box(rect), let .highlight(rect), let .blur(rect, _): return rect.width < least || rect.height < least
        case let .pen(points): return points.count < 2
        case let .text(text, _): return text.allSatisfy(\.isWhitespace)
        }
    }
}

/// What has been drawn, with undo and redo.
public struct Drawing: Sendable {
    public private(set) var marks: [Mark] = []
    private var undone: [Mark] = []

    public init() {}

    public var canUndo: Bool { !marks.isEmpty }
    public var canRedo: Bool { !undone.isEmpty }

    public mutating func add(_ mark: Mark) {
        marks.append(mark)
        undone = []
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let last = marks.popLast() else { return false }
        undone.append(last)
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let last = undone.popLast() else { return false }
        marks.append(last)
        return true
    }
}
