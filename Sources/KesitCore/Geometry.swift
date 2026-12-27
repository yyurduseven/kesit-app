import CoreGraphics

/// Where things go: selections in pixels, labels, the preview and the drawing toolbar. View and screen rectangles are
/// AppKit's (origin at the bottom left); image rectangles are in whole pixels from the top left.
public enum Geometry {
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// On a display's own pixel grid, and inside it.
    public static func snapped(_ point: CGPoint, in size: CGSize, scale: CGFloat) -> CGPoint {
        CGPoint(x: clamp((point.x * scale).rounded() / scale, 0, size.width), y: clamp((point.y * scale).rounded() / scale, 0, size.height))
    }

    /// The same place, or a pixel nearer to the corner in each direction where the area between them would have an odd side.
    public static func evened(_ point: CGPoint, from corner: CGPoint, scale: CGFloat) -> CGPoint {
        func even(_ at: CGFloat, _ from: CGFloat) -> CGFloat {
            let pixels = Int(((at - from) * scale).rounded())
            return pixels % 2 == 0 ? at : from + CGFloat(pixels - pixels.signum()) / scale
        }
        return CGPoint(x: even(point.x, corner.x), y: even(point.y, corner.y))
    }

    /// The whole pixels of an image that a selection covers. The scale comes from the image itself (its pixels against
    /// the view's points), so it is right on every display, whatever factor the display uses.
    public static func pixelRect(_ rect: CGRect, viewSize: CGSize, imageWidth: Int, imageHeight: Int) -> CGRect {
        guard viewSize.width > 0, viewSize.height > 0 else { return .zero }
        let sx = CGFloat(imageWidth) / viewSize.width, sy = CGFloat(imageHeight) / viewSize.height
        let left = clamp((rect.minX * sx).rounded(), 0, CGFloat(imageWidth))
        let right = clamp((rect.maxX * sx).rounded(), 0, CGFloat(imageWidth))
        let top = clamp(((viewSize.height - rect.maxY) * sy).rounded(), 0, CGFloat(imageHeight))
        let bottom = clamp(((viewSize.height - rect.minY) * sy).rounded(), 0, CGFloat(imageHeight))
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// The label beside the pointer: below and to the right, or on the other side where the screen ends.
    public static func labelOrigin(pointer: CGPoint, size: CGSize, bounds: CGRect, gap: CGFloat = 14) -> CGPoint {
        var x = pointer.x + gap
        if x + size.width > bounds.maxX - 4 { x = pointer.x - gap - size.width }
        var y = pointer.y - gap - size.height
        if y < bounds.minY + 4 { y = pointer.y + gap }
        return CGPoint(x: clamp(x, bounds.minX + 4, max(bounds.minX + 4, bounds.maxX - size.width - 4)),
                       y: clamp(y, bounds.minY + 4, max(bounds.minY + 4, bounds.maxY - size.height - 4)))
    }

    /// Beside a place that has to stay in sight: to its lower right or, when an area reaches from `corner` to it, on the area's
    /// outer side. Where the screen ends it goes to the other side, in each direction by itself.
    public static func beside(_ point: CGPoint, size: CGSize, bounds: CGRect, from corner: CGPoint? = nil, gap: CGFloat = 18) -> CGPoint {
        func place(_ at: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat, prefersHigh: Bool) -> CGFloat {
            let above = at + gap, below = at - gap - length, fitsAbove = above + length <= high - 4, fitsBelow = below >= low + 4
            if prefersHigh ? fitsAbove : !fitsBelow && fitsAbove { return above }
            if fitsBelow { return below }
            // Neither: a screen that small doesn't exist, but nothing may be drawn outside of it.
            return clamp(high - at > at - low ? above : below, low + 4, max(low + 4, high - 4 - length))
        }
        return CGPoint(x: place(point.x, size.width, bounds.minX, bounds.maxX, prefersHigh: corner.map { $0.x <= point.x } ?? true),
                       y: place(point.y, size.height, bounds.minY, bounds.maxY, prefersHigh: corner.map { $0.y < point.y } ?? false))
    }

    /// The preview's picture, fitted into a box; small captures keep their own size.
    public static func fitted(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let factor = min(1, box.width / size.width, box.height / size.height)
        return CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
    }

    /// The bottom right corner of a screen's free area.
    public static func previewFrame(size: CGSize, visibleFrame: CGRect, margin: CGFloat = 16) -> CGRect {
        CGRect(x: visibleFrame.maxX - size.width - margin, y: visibleFrame.minY + margin, width: size.width, height: size.height)
    }

    public struct EditorLayout: Equatable {
        /// Where the picture stands, in the screen's own points.
        public var image: CGRect
        public var toolbar: CGRect
        /// Points on screen for each point of the picture; 1 unless it had to shrink to fit.
        public var fit: CGFloat
    }

    /// The picture stays where it was captured when it can, so drawing happens "on the screen"; a picture too large for
    /// that shrinks to leave room for the toolbar. The toolbar sits under the picture, or over it when there is no room.
    public static func editorLayout(imageSize: CGSize, origin: CGPoint?, screen: CGSize, toolbar: CGSize) -> EditorLayout {
        // Under the toolbar there is room for one line of words.
        let margin: CGFloat = 24, foot: CGFloat = 44, gap: CGFloat = 12
        let room = CGSize(width: screen.width - 2 * margin, height: screen.height - margin - foot - toolbar.height - gap)
        let fit = min(1, room.width / max(imageSize.width, 1), room.height / max(imageSize.height, 1))
        let size = CGSize(width: imageSize.width * fit, height: imageSize.height * fit)
        var frame: CGRect
        if let origin, fit == 1 {
            frame = CGRect(origin: origin, size: size)
            frame.origin.x = clamp(frame.minX, 0, screen.width - size.width)
            frame.origin.y = clamp(frame.minY, 0, screen.height - size.height)
        } else {
            frame = CGRect(x: ((screen.width - size.width) / 2).rounded(),
                           y: ((screen.height - size.height + toolbar.height + gap + foot - margin) / 2).rounded(), width: size.width, height: size.height)
        }
        var bar = CGRect(x: (frame.midX - toolbar.width / 2).rounded(), y: frame.minY - gap - toolbar.height,
                         width: toolbar.width, height: toolbar.height)
        if bar.minY < 8 { bar.origin.y = frame.maxY + gap }
        // Neither under nor over: the picture is as tall as the screen, so the bar lies on its lower edge.
        if bar.maxY > screen.height - 8 { bar.origin.y = max(frame.minY + gap, 8) }
        bar.origin.x = clamp(bar.minX, 8, max(8, screen.width - toolbar.width - 8))
        return EditorLayout(image: frame, toolbar: bar, fit: fit)
    }

    /// The size a video is written at. H.264 needs even sides, and Apple's encoder and most players stop at level 5.2:
    /// 4096 pixels on a side and 36,864 macroblocks. A portrait 5K screen is over that, so it is scaled down.
    public static func videoSize(pixelWidth: Int, pixelHeight: Int) -> (width: Int, height: Int) {
        let w = CGFloat(max(pixelWidth, 2)), h = CGFloat(max(pixelHeight, 2))
        let factor = min(1, 4096 / max(w, h), (CGFloat(36_864 * 256) / (w * h)).squareRoot())
        func even(_ value: CGFloat) -> Int { max(2, Int((value * factor + 0.001).rounded(.down)) / 2 * 2) }
        return (even(w), even(h))
    }

    /// The part of a display to record and the size to write it at. The part begins on a whole pixel and has even sides, so
    /// that each pixel of the screen is one of the video's: half a pixel more or less would make all writing soft.
    public static func videoArea(_ area: CGRect, scale: CGFloat) -> (area: CGRect, width: Int, height: Int) {
        guard scale > 0 else { return (area, 2, 2) }
        let left = (area.minX * scale).rounded(), top = (area.minY * scale).rounded()
        let width = max(2, Int((area.maxX * scale).rounded() - left) / 2 * 2), height = max(2, Int((area.maxY * scale).rounded() - top) / 2 * 2)
        let size = videoSize(pixelWidth: width, pixelHeight: height)
        return (CGRect(x: left / scale, y: top / scale, width: CGFloat(width) / scale, height: CGFloat(height) / scale), size.width, size.height)
    }

    static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(value, low), max(low, high)) }
}

/// Which displays there are, where they stand and how dense they are. macOS says "the screens changed" for much less, for
/// instance each time the brightness range of an HDR display moves; two layouts tell whether it concerns a selection.
public struct ScreenLayout: Equatable, Sendable {
    public struct Display: Equatable, Sendable {
        public var id: UInt32
        /// In AppKit's screen coordinates.
        public var frame: CGRect
        public var scale: CGFloat

        public init(id: UInt32, frame: CGRect, scale: CGFloat) {
            self.id = id
            self.frame = frame
            self.scale = scale
        }
    }

    private let displays: [UInt32: Display]

    /// Their order says nothing: macOS puts the one with the menu bar first.
    public init(_ displays: [Display]) { self.displays = Dictionary(displays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
}

/// A window that can be picked. The list comes front to back.
public protocol PickableWindow {
    /// In AppKit's screen coordinates.
    var frame: CGRect { get }
}

extension Sequence where Element: PickableWindow {
    /// The frontmost one under the pointer. On a screen's topmost row of pixels the pointer stands on the upper edge itself,
    /// which `CGRect.contains` leaves out, and beside the lower edge of a window above, which it would take instead.
    public func under(_ pointer: CGPoint) -> Element? {
        first { pointer.x >= $0.frame.minX && pointer.x < $0.frame.maxX && pointer.y > $0.frame.minY && pointer.y <= $0.frame.maxY }
    }
}
