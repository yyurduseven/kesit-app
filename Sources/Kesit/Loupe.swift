import AppKit
import KesitCore

/// The magnifier beside the pointer while an area is chosen: the screen's own pixels, each a square of eight points, with the
/// cut between them. What will be captured is bright and the rest is dark, so that the last pixel on either side can be told.
/// Under it stand the place and the size in pixels.
///
/// It shows the frozen screen's own memory, enlarged by the graphics processor: nothing is copied and nothing is drawn anew
/// while the pointer moves. It is part of the selection's window, which is never in a capture: the picture was taken before.
@MainActor
final class Loupe {
    static let cell: CGFloat = 8
    private static let side = CGFloat(LoupeView.cells) * cell, inset: CGFloat = 6, line: CGFloat = 16
    /// Of the edge that the arrow keys move. Told by its width and by its name as well.
    static let active = CGColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)

    let plate = CALayer()
    /// Dark where the screen has ended.
    private let glass = CALayer()
    private let pixels = CALayer()
    private let grid = CAShapeLayer()
    private let shades = (0..<4).map { _ in CALayer() }
    /// The cut: dark and wide under light and thin, first the one from left to right.
    private let cuts = (0..<4).map { _ in CALayer() }
    private let lines = (0..<3).map { _ in CATextLayer() }
    nonisolated(unsafe) private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    init(scale: CGFloat) {
        plate.backgroundColor = CGColor(gray: 0.08, alpha: 0.97)
        plate.cornerRadius = 10
        plate.borderWidth = 1
        plate.borderColor = CGColor(gray: 1, alpha: 0.16)
        glass.backgroundColor = CGColor(gray: 0.02, alpha: 1)
        glass.masksToBounds = true
        glass.cornerRadius = 5
        pixels.magnificationFilter = .nearest
        pixels.minificationFilter = .nearest
        pixels.contentsGravity = .resize
        glass.addSublayer(pixels)
        // One of the display's pixels wide, gray on whatever lies under it.
        let thin = 1 / scale, path = CGMutablePath()
        for index in 1..<LoupeView.cells {
            let at = CGFloat(index) * Self.cell
            path.addRect(CGRect(x: at, y: 0, width: thin, height: Self.side))
            path.addRect(CGRect(x: 0, y: at, width: Self.side, height: thin))
        }
        grid.path = path
        grid.fillColor = CGColor(gray: 0.5, alpha: 0.38)
        grid.contentsScale = scale
        for shade in shades {
            shade.backgroundColor = CGColor(gray: 0, alpha: 0.6)
            glass.addSublayer(shade)
        }
        glass.addSublayer(grid)
        cuts.forEach { glass.addSublayer($0) }
        plate.addSublayer(glass)
        for text in lines {
            text.font = Self.font
            text.fontSize = Self.font.pointSize
            text.alignmentMode = .center
            text.contentsScale = scale
            text.foregroundColor = CGColor(gray: 1, alpha: 1)
            plate.addSublayer(text)
        }
        lines[2].foregroundColor = Self.active
        plate.isHidden = true
    }

    /// The frozen screen, or nothing: with the selection it has to go from here too.
    var picture: Any? {
        get { pixels.contents }
        set { pixels.contents = newValue }
    }

    /// What it shows now.
    private(set) var view: LoupeView?

    func hide() {
        plate.isHidden = true
        view = nil
    }

    static func size(hasArea: Bool, hasEdge: Bool) -> CGSize {
        CGSize(width: side + 2 * inset, height: side + 2 * inset + line * CGFloat(1 + (hasArea ? 1 : 0) + (hasEdge ? 1 : 0)) + 2)
    }

    /// `area` in the picture's pixels, from its top left. `edge` is the one the keys move.
    func show(_ view: LoupeView, area: CGRect?, edge: Aim.Edge?, at origin: CGPoint) {
        self.view = view
        let size = Self.size(hasArea: area != nil, hasEdge: edge != nil), cell = Self.cell
        plate.isHidden = false
        plate.frame = CGRect(origin: origin, size: size)
        glass.frame = CGRect(x: Self.inset, y: size.height - Self.inset - Self.side, width: Self.side, height: Self.side)
        func place(_ pixels: CGRect) -> CGRect {
            let place = view.place(pixels)
            return CGRect(x: place.minX * cell, y: place.minY * cell, width: place.width * cell, height: place.height * cell)
        }
        pixels.frame = place(view.seen)
        pixels.contentsRect = view.unitRect
        // A line or a single point is no area yet, and there is nothing to tell inside from outside.
        let part = area.flatMap { $0.isEmpty ? nil : $0 }
        shades.forEach { $0.isHidden = part == nil }
        if let part {
            let hole = place(part), side = Self.side
            // An area with nothing of it in sight leaves all of it dark.
            shades[0].frame = hole.isEmpty ? CGRect(x: 0, y: 0, width: side, height: side) : CGRect(x: 0, y: hole.maxY, width: side, height: side - hole.maxY)
            shades[1].frame = hole.isEmpty ? .zero : CGRect(x: 0, y: 0, width: side, height: hole.minY)
            shades[2].frame = hole.isEmpty ? .zero : CGRect(x: 0, y: hole.minY, width: hole.minX, height: hole.height)
            shades[3].frame = hole.isEmpty ? .zero : CGRect(x: hole.maxX, y: hole.minY, width: side - hole.maxX, height: hole.height)
        }
        let middle = Self.side / 2, moves = [edge == .top || edge == .bottom, edge == .left || edge == .right]
        for (index, cut) in cuts.enumerated() {
            let isUpright = index % 2 == 1, isActive = moves[index % 2], width: CGFloat = (index < 2 ? 3 : 1) + (isActive ? 1 : 0)
            cut.frame = isUpright ? CGRect(x: middle - width / 2, y: 0, width: width, height: Self.side) : CGRect(x: 0, y: middle - width / 2, width: Self.side, height: width)
            cut.backgroundColor = index < 2 ? CGColor(gray: 0, alpha: 0.7) : isActive ? Self.active : CGColor(gray: 1, alpha: 1)
        }
        // The one that moves lies over the other.
        for (index, cut) in cuts.enumerated() { cut.zPosition = moves[index % 2] ? 1 : 0 }
        var top = glass.frame.minY - Self.inset + 2
        for (text, words) in zip(lines, [L.place(view.x, view.y), area.map { L.pixels(Int($0.width), Int($0.height)) }, edge.map(L.edge)]) {
            text.isHidden = words == nil
            guard let words else { continue }
            top -= Self.line
            text.frame = CGRect(x: 2, y: top, width: size.width - 4, height: Self.line)
            // Written anew only when it says something else.
            if text.string as? String != words { text.string = words }
        }
    }

    /// For the checks: what stands under it, and where the enlarged pixels are, in the selection's view.
    var words: [String] { plate.isHidden ? [] : lines.filter { !$0.isHidden }.compactMap { $0.string as? String } }
    var wordsAreInside: Bool { lines.filter { !$0.isHidden }.allSatisfy { CGRect(origin: .zero, size: plate.frame.size).contains($0.frame) && !$0.frame.insetBy(dx: 0, dy: 1).intersects(glass.frame) } }
    var glassFrame: CGRect { glass.frame.offsetBy(dx: plate.frame.minX, dy: plate.frame.minY) }
}
