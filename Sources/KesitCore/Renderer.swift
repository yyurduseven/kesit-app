import CoreGraphics
import CoreText
import Foundation

/// Draws a capture and its marks. The drawing view and the saved file use the same code, so what is on screen is what
/// is saved. Contexts are set up in image pixels with the origin at the top left and y growing downwards.
public struct Renderer {
    public static let red = CGColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)
    static let yellow = CGColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 0.38)
    static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    public let image: CGImage
    /// Pixels per point of the display the capture came from: lines and text have the same size on every display.
    public let scale: CGFloat
    /// The blurred areas' colors, worked out once for each mark.
    private var patches: [Patch] = []

    private struct Patch {
        let mark: Mark
        let cells: CGImage
    }

    public init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }

    /// The font the text tool writes in, for a scale.
    public static func font(scale: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.emphasizedSystem, 20 * scale, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 20 * scale, nil)
    }

    public static func lineHeight(scale: CGFloat) -> CGFloat {
        let font = font(scale: scale)
        return ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
    }

    // MARK: Drawing

    public mutating func draw(_ marks: [Mark], in context: CGContext) {
        context.saveGState()
        // The image is drawn upright in a top-left context.
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.restoreGState()
        drawMarks(marks, in: context)
    }

    /// Only the marks, for a view that shows the picture under them itself. Nothing in them looks at what lies below
    /// except the blur, which works from the image, so both ways look the same.
    public mutating func drawMarks(_ marks: [Mark], in context: CGContext) {
        for mark in marks { draw(mark, in: context) }
        patches.removeAll { patch in !marks.contains(patch.mark) }
    }

    private mutating func draw(_ mark: Mark, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        switch mark {
        case let .arrow(from, to):
            context.addPath(Self.arrowPath(from: from, to: to, width: 4.5 * scale))
            context.setFillColor(Self.red)
            context.fillPath()
        case let .box(rect):
            let radius = min(4 * scale, rect.width / 2, rect.height / 2)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setStrokeColor(Self.red)
            context.setLineWidth(3.5 * scale)
            context.strokePath()
        case let .pen(points):
            context.addPath(Self.penPath(points))
            context.setStrokeColor(Self.red)
            context.setLineWidth(3.5 * scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
        case let .text(text, origin):
            drawText(text, at: origin, in: context)
        case let .highlight(rect):
            context.setFillColor(Self.yellow)
            context.fill(rect)
        case let .blur(rect, seed):
            let area = Self.imageArea(rect, of: image)
            guard let cells = patch(for: mark, area: area, seed: seed) else { return }
            context.clip(to: area)
            context.translateBy(x: area.minX, y: area.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.setBlendMode(.copy)
            context.draw(cells, in: CGRect(origin: .zero, size: area.size))
        }
    }

    /// Whole pixels inside the image.
    static func imageArea(_ rect: CGRect, of image: CGImage) -> CGRect {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return area.isNull ? .zero : area
    }

    private mutating func patch(for mark: Mark, area: CGRect, seed: UInt64) -> CGImage? {
        if let known = patches.first(where: { $0.mark == mark }) { return known.cells }
        guard let cells = Blur.cells(of: image, area: area, scale: scale, seed: seed) else { return nil }
        patches.append(Patch(mark: mark, cells: cells))
        return cells
    }

    private func drawText(_ text: String, at origin: CGPoint, in context: CGContext) {
        let font = Self.font(scale: scale)
        let ascent = CTFontGetAscent(font), height = Self.lineHeight(scale: scale)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.setLineJoin(.round)
        let lines = lines(of: text, from: origin.x)
        // A white edge first, then the letters: readable on any background.
        for pass in [CGTextDrawingMode.stroke, .fill] {
            context.setTextDrawingMode(pass)
            for (index, line) in lines.enumerated() {
                context.setStrokeColor(Self.white)
                context.setFillColor(Self.red)
                context.setLineWidth(3.5 * scale)
                context.textPosition = CGPoint(x: origin.x, y: origin.y + ascent + CGFloat(index) * height)
                CTLineDraw(line, context)
            }
        }
    }

    /// The text's lines: the ones typed, and those that end at the picture's right edge, as they do while it is typed.
    func lines(of text: String, from x: CGFloat) -> [CTLine] {
        // Measured at the size it is typed in: the system font's letters stand closer in a larger size, and a word would
        // jump to another line when the text is finished.
        let room = Double(max((CGFloat(image.width) - x) / scale, 20))
        func string(_ text: Substring, scale: CGFloat) -> CFAttributedString? {
            CFAttributedStringCreate(nil, String(text) as CFString, [kCTFontAttributeName: Self.font(scale: scale), kCTForegroundColorFromContextAttributeName: true] as CFDictionary)
        }
        // Pasted text may end its lines with two characters, which Swift counts as one that isn't "\n".
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).flatMap { typed -> [CTLine] in
            guard let measured = string(typed, scale: 1), let drawn = string(typed, scale: scale) else { return [] }
            let length = CFAttributedStringGetLength(drawn)
            guard length > 0 else { return [CTLineCreateWithAttributedString(drawn)] }
            let ruler = CTTypesetterCreateWithAttributedString(measured), setter = CTTypesetterCreateWithAttributedString(drawn)
            var lines: [CTLine] = [], start = 0
            while start < length {
                let count = max(1, CTTypesetterSuggestLineBreak(ruler, start, room))
                lines.append(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)))
                start += count
            }
            return lines
        }
    }

    /// Where a text has to begin for all its lines to be on the picture: one begun at an edge moves in.
    public func fitted(_ origin: CGPoint, for text: String) -> CGPoint {
        let x = max(0, origin.x), height = CGFloat(lines(of: text, from: x).count) * Self.lineHeight(scale: scale)
        return CGPoint(x: x, y: max(0, min(origin.y, CGFloat(image.height) - height)))
    }

    // MARK: Shapes

    /// A shaft that widens towards a solid head.
    static func arrowPath(from: CGPoint, to: CGPoint, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0 else { return path }
        let along = CGVector(dx: (to.x - from.x) / length, dy: (to.y - from.y) / length)
        func point(_ distance: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: from.x + along.dx * distance - along.dy * side, y: from.y + along.dy * distance + along.dx * side)
        }
        let head = min(width * 4.6, length * 0.6), half = head * 0.42
        let neck = length - head * 0.86, thick = min(width * 0.62, half * 0.6), thin = thick * 0.45
        path.move(to: point(0, thin))
        path.addLine(to: point(neck, thick))
        path.addLine(to: point(length - head, half))
        path.addLine(to: point(length, 0))
        path.addLine(to: point(length - head, -half))
        path.addLine(to: point(neck, -thick))
        path.addLine(to: point(0, -thin))
        path.closeSubpath()
        return path
    }

    /// The pen's points joined through their midpoints, which rounds off the pointer's steps.
    static func penPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) {
            path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        path.addLine(to: last)
        return path
    }

    // MARK: Saving

    /// The capture with its marks as one flat image: under a blur only the blur's few colors remain.
    public mutating func flattened(_ marks: [Mark]) -> CGImage? {
        guard let context = Bitmap.context(width: image.width, height: image.height, like: image) else { return nil }
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        draw(marks, in: context)
        return context.makeImage()
    }
}

public enum Bitmap {
    /// An 8-bit context in the image's own color space (sRGB when that can't be drawn into).
    static func context(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        for space in [own, CGColorSpace(name: CGColorSpace.sRGB)] {
            if let space, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: space, bitmapInfo: info) { return context }
        }
        return nil
    }

    /// A copy of part of a picture that lies in someone else's memory (blue, green, red, alpha; top row first), taken
    /// without an image of the whole.
    public static func crop(base: UnsafeRawPointer, bytesPerRow: Int, width: Int, height: Int, space: CGColorSpace, to rect: CGRect) -> CGImage? {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        let columns = Int(area.width), rows = Int(area.height)
        guard let context = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let target = context.data else { return nil }
        for row in 0..<rows {
            memcpy(target + row * context.bytesPerRow, base + (Int(area.minY) + row) * bytesPerRow + Int(area.minX) * 4, columns * 4)
        }
        return context.makeImage()
    }

    /// A copy of part of an image. `CGImage.cropping(to:)` would keep the whole screen's image in memory with it.
    public static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        guard rect.width >= 1, rect.height >= 1, let part = image.cropping(to: rect),
              let context = context(width: part.width, height: part.height, like: image) else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        return context.makeImage()
    }
}
