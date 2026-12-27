import CoreGraphics
import Testing
@testable import KesitCore

/// An area chosen with the arrow keys.
@Suite struct AimTests {
    private let size = CGSize(width: 300, height: 200)

    @Test func itBeginsBetweenTwoPixels() {
        #expect(Aim(at: CGPoint(x: 100.2, y: 80.3), in: size, scale: 2).point == CGPoint(x: 100, y: 80.5))
        #expect(Aim(at: CGPoint(x: 100.2, y: 80.6), in: size, scale: 1).point == CGPoint(x: 100, y: 81))
        #expect(Aim(at: CGPoint(x: 900, y: -4), in: size, scale: 2).point == CGPoint(x: 300, y: 0))
    }

    @Test func itMovesByPixelsAndStopsAtTheEdges() {
        var aim = Aim(at: CGPoint(x: 100, y: 80), in: size, scale: 2)
        aim.move(right: 1, up: 0)
        aim.move(right: 0, up: -10)
        #expect(aim.point == CGPoint(x: 100.5, y: 75))
        aim.move(right: 10_000, up: 10_000)
        #expect(aim.point == CGPoint(x: 300, y: 200))
        aim.move(right: -1, up: 0)
        #expect(aim.point == CGPoint(x: 299.5, y: 200))
    }

    @Test func theAreaLiesBetweenTheCornerAndTheAim() {
        var aim = Aim(at: CGPoint(x: 100, y: 80), in: size, scale: 2)
        #expect(aim.rect == nil)
        aim.setCorner()
        #expect(aim.rect == CGRect(x: 100, y: 80, width: 0, height: 0))
        aim.move(right: 80, up: -40)
        #expect(aim.rect == CGRect(x: 100, y: 60, width: 40, height: 20))
    }

    /// The first corner can be put right without starting over.
    @Test func settingItAgainTakesTheOtherCorner() {
        var aim = Aim(at: CGPoint(x: 100, y: 80), in: size, scale: 1)
        aim.setCorner()
        aim.move(right: 50, up: 30)
        aim.setCorner()
        aim.move(right: -10, up: 0)
        #expect(aim.rect == CGRect(x: 90, y: 80, width: 60, height: 30))
    }

    /// Which of its two edges the keys moved last, whatever corner they hold.
    @Test func itKnowsTheEdgeThatMoves() {
        var aim = Aim(from: CGPoint(x: 100, y: 120), to: CGPoint(x: 180, y: 40), in: size, scale: 2)
        #expect(aim.rect == CGRect(x: 100, y: 40, width: 80, height: 80) && aim.edge == nil)
        aim.move(right: 1, up: 0)
        #expect(aim.edge == .right && aim.rect == CGRect(x: 100, y: 40, width: 80.5, height: 80))
        aim.move(right: 0, up: 1)
        #expect(aim.edge == .bottom && aim.rect == CGRect(x: 100, y: 40.5, width: 80.5, height: 79.5))
        aim.setCorner()
        #expect(aim.edge == .top && aim.point == CGPoint(x: 100, y: 120))
        aim.move(right: -2, up: 0)
        #expect(aim.edge == .left && aim.rect == CGRect(x: 99, y: 40.5, width: 81.5, height: 79.5))
        // Past the other edge it is that one's turn.
        aim.move(right: 1000, up: 0)
        #expect(aim.edge == .right)
        // The pointer moves both at once.
        aim.go(to: CGPoint(x: 10, y: 10))
        #expect(aim.edge == nil)
        // What the crosshair did before there was an area names no edge of it.
        var fresh = Aim(at: .zero, in: size, scale: 1)
        fresh.move(right: 5, up: 0)
        fresh.setCorner()
        #expect(fresh.edge == nil)
        fresh.move(right: 0, up: 5)
        #expect(fresh.edge == .top)
    }

    /// For a video: whichever way it is made, the recorder takes all of it, to the last pixel that was shown.
    @Test(arguments: [1.0, 2.0])
    func aVideosAreaHasEvenSides(scale: CGFloat) {
        func isWhole(_ rect: CGRect) -> Bool {
            let pixels = CGSize(width: rect.width * scale, height: rect.height * scale), made = Geometry.videoArea(rect, scale: scale)
            return Int(pixels.width) % 2 == 0 && Int(pixels.height) % 2 == 0 && made.width == Int(pixels.width) && made.height == Int(pixels.height)
        }
        let corner = CGPoint(x: 101, y: 121)
        for end in [CGPoint(x: 178, y: 44), CGPoint(x: 20, y: 160), CGPoint(x: 180.5, y: 199.5), CGPoint(x: 300, y: 0), CGPoint(x: 0, y: 200)] {
            var aim = Aim(from: corner, to: end, in: size, scale: scale, isEven: true)
            #expect(aim.rect.map(isWhole) == true && abs(aim.point.x - end.x) * scale <= 1 && abs(aim.point.y - end.y) * scale <= 1)
            // One press goes on by two pixels, ⇧ and ⌥ by as many as always.
            for (right, up, far) in [(1, 0, 2), (0, -1, 2), (-10, 0, 10), (0, 100, 100)] {
                aim.go(to: CGPoint(x: 150, y: 90))
                let before = aim.point
                aim.move(right: right, up: up)
                #expect(aim.rect.map(isWhole) == true && (abs(aim.point.x - before.x) + abs(aim.point.y - before.y)) * scale == CGFloat(far))
            }
        }
        var alone = Aim(at: corner, in: size, scale: scale, isEven: true)
        alone.move(right: 1, up: 0)
        #expect(alone.point.x == 101 + 1 / scale)
    }

    @Test func goingRound() {
        #expect(Round.next(after: nil, by: 1, of: 3) == 0)
        #expect(Round.next(after: nil, by: -1, of: 3) == 2)
        #expect(Round.next(after: 2, by: 1, of: 3) == 0)
        #expect(Round.next(after: 0, by: -1, of: 3) == 2)
        #expect(Round.next(after: 0, by: 1, of: 1) == 0)
        #expect(Round.next(after: nil, by: 1, of: 0) == nil)
    }
}

/// Marks put on a picture with the keys.
@Suite struct HeldMarkTests {
    private static func renderer(_ width: Int, _ height: Int, scale: CGFloat = 2) -> Renderer {
        Renderer(image: Fixture.image(width: width, height: height) { x, y in (UInt8(x % 250), UInt8(y % 250), 90) }, scale: scale)
    }

    @Test(arguments: [Tool.arrow, .box, .highlight, .blur], [(1200, 800), (120, 90), (3024, 1964), (2000, 30)])
    func oneBeginsInTheMiddle(_ tool: Tool, _ size: (Int, Int)) throws {
        let renderer = Self.renderer(size.0, size.1), mark = try #require(renderer.middle(tool, seed: 5))
        let whole = CGRect(x: 0, y: 0, width: size.0, height: size.1), middle = CGPoint(x: whole.midX, y: whole.midY), frame = renderer.frame(of: mark)
        #expect(!mark.isEmpty(scale: 2))
        if case let .arrow(_, tip) = mark { #expect(tip == middle) } else { #expect(abs(frame.midX - middle.x) <= 1 && abs(frame.midY - middle.y) <= 1 && whole.contains(frame)) }
    }

    @Test func thePenAndTheTextHaveNone() {
        #expect(Self.renderer(400, 300).middle(.pen, seed: 0) == nil && Self.renderer(400, 300).middle(.text, seed: 0) == nil)
    }

    @Test func itMovesAsFarAsTheEdges() {
        let renderer = Self.renderer(400, 300), box = Mark.box(CGRect(x: 100, y: 100, width: 80, height: 40))
        #expect(renderer.moved(box, by: CGVector(dx: 5, dy: -7)) == .box(CGRect(x: 105, y: 93, width: 80, height: 40)))
        #expect(renderer.moved(box, by: CGVector(dx: 900, dy: 900)) == .box(CGRect(x: 320, y: 260, width: 80, height: 40)))
        #expect(renderer.moved(box, by: CGVector(dx: -900, dy: -900)) == .box(CGRect(x: 0, y: 0, width: 80, height: 40)))
        #expect(renderer.moved(.blur(CGRect(x: 0, y: 0, width: 80, height: 40), seed: 9), by: CGVector(dx: 1, dy: 1)) == .blur(CGRect(x: 1, y: 1, width: 80, height: 40), seed: 9))
        #expect(renderer.moved(.arrow(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 90, y: 20)), by: CGVector(dx: -80, dy: -80)) == .arrow(from: CGPoint(x: 0, y: 40), to: CGPoint(x: 40, y: 0)))
    }

    /// Larger than the picture, it goes no farther out, and nothing makes it jump.
    @Test func oneThatDoesNotFitStays() {
        let renderer = Self.renderer(100, 100), large = Mark.box(CGRect(x: 0, y: 0, width: 140, height: 140))
        for way in [CGVector(dx: 5, dy: 5), CGVector(dx: -5, dy: -5)] { #expect(renderer.moved(large, by: way) == large) }
    }

    @Test func itsLowerRightCornerChangesTheSize() {
        let renderer = Self.renderer(400, 300), box = Mark.box(CGRect(x: 100, y: 100, width: 80, height: 40))
        #expect(renderer.resized(box, by: CGVector(dx: 20, dy: -10)) == .box(CGRect(x: 100, y: 100, width: 100, height: 30)))
        #expect(renderer.resized(box, by: CGVector(dx: 900, dy: 900)) == .box(CGRect(x: 100, y: 100, width: 300, height: 200)))
        // It never gets so small that it would count as a slip of the hand.
        let small = renderer.resized(box, by: CGVector(dx: -900, dy: -900))
        #expect(small == .box(CGRect(x: 100, y: 100, width: 16, height: 16)) && !small.isEmpty(scale: 2))
    }

    @Test func anArrowKeepsItsTip() {
        let renderer = Self.renderer(400, 300), arrow = Mark.arrow(from: CGPoint(x: 50, y: 150), to: CGPoint(x: 100, y: 100))
        #expect(renderer.resized(arrow, by: CGVector(dx: 10, dy: 10)) == .arrow(from: CGPoint(x: 60, y: 160), to: CGPoint(x: 100, y: 100)))
        #expect(renderer.resized(arrow, by: CGVector(dx: 50, dy: -50)) == arrow)
        #expect(renderer.resized(arrow, by: CGVector(dx: -900, dy: 900)) == .arrow(from: CGPoint(x: 0, y: 300), to: CGPoint(x: 100, y: 100)))
    }

    /// A text moves with all its lines on the picture, and its frame holds what is drawn.
    @Test func aTextStaysOnThePicture() {
        let renderer = Self.renderer(400, 300), text = Mark.text("Bunu taşı", at: CGPoint(x: 100, y: 100)), frame = renderer.frame(of: text)
        #expect(frame.width > 60 && frame.height == Renderer.lineHeight(scale: 2))
        guard case let .text(_, far) = renderer.moved(text, by: CGVector(dx: 900, dy: 900)) else { return #expect(Bool(false)) }
        #expect(far.x + frame.width <= 400 && far.x + frame.width > 385 && abs(far.y + frame.height - 300) < 1)
        // On as many lines as before, also when it is pushed on at the edge.
        let there = renderer.moved(text, by: CGVector(dx: 900, dy: 900))
        #expect(renderer.frame(of: there).height == frame.height && renderer.moved(there, by: CGVector(dx: 20, dy: 0)) == there)
        #expect(renderer.resized(text, by: CGVector(dx: 20, dy: 20)) == text)
    }
}
