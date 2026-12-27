import CoreGraphics
import Testing
@testable import KesitCore

/// What the magnifier shows and where it stands.
@Suite struct LoupeTests {
    @Test(arguments: [1.0, 2.0])
    func theCutIsInTheMiddle(scale: CGFloat) {
        let size = CGSize(width: 300, height: 200), view = LoupeView(at: CGPoint(x: 100, y: 150), viewSize: size, imageWidth: Int(300 * scale), imageHeight: Int(200 * scale))
        #expect(view.x == Int(100 * scale) && view.y == Int(50 * scale))
        #expect(view.seen == CGRect(x: 100 * scale - 8, y: 50 * scale - 8, width: 16, height: 16))
        // The pixel to the lower right of the cut is the first of the lower right quarter.
        #expect(view.place(CGRect(x: 100 * scale, y: 50 * scale, width: 1, height: 1)) == CGRect(x: 8, y: 7, width: 1, height: 1))
        #expect(view.place(CGRect(x: 100 * scale - 1, y: 50 * scale - 1, width: 1, height: 1)) == CGRect(x: 7, y: 8, width: 1, height: 1))
        let unit = view.unitRect
        #expect(abs(unit.minX * 300 * scale - (100 * scale - 8)) < 1e-9 && abs((1 - unit.maxY) * 200 * scale - (50 * scale - 8)) < 1e-9 && abs(unit.width * 300 * scale - 16) < 1e-9)
    }

    @Test func halfAPointIsAPixelOnADenseDisplay() {
        let size = CGSize(width: 300, height: 200)
        #expect(LoupeView(at: CGPoint(x: 100.5, y: 99.5), viewSize: size, imageWidth: 600, imageHeight: 400).x == 201)
        #expect(LoupeView(at: CGPoint(x: 100.5, y: 99.5), viewSize: size, imageWidth: 600, imageHeight: 400).y == 201)
    }

    /// At the edge of the screen less is seen, and it stays on its side of the cut.
    @Test func theScreensEdge() {
        let size = CGSize(width: 300, height: 200)
        let corner = LoupeView(at: CGPoint(x: 0, y: 200), viewSize: size, imageWidth: 600, imageHeight: 400)
        #expect(corner.x == 0 && corner.y == 0 && corner.seen == CGRect(x: 0, y: 0, width: 8, height: 8) && corner.place(corner.seen) == CGRect(x: 8, y: 0, width: 8, height: 8))
        let other = LoupeView(at: CGPoint(x: 300, y: 0), viewSize: size, imageWidth: 600, imageHeight: 400)
        #expect(other.x == 600 && other.y == 400 && other.seen == CGRect(x: 592, y: 392, width: 8, height: 8) && other.place(other.seen) == CGRect(x: 0, y: 8, width: 8, height: 8))
        #expect(LoupeView(at: CGPoint(x: -50, y: 900), viewSize: size, imageWidth: 600, imageHeight: 400) == corner)
    }

    @Test func whatIsOutsideTheSquareIsCutOff() {
        let view = LoupeView(at: CGPoint(x: 100, y: 100), viewSize: CGSize(width: 300, height: 200), imageWidth: 300, imageHeight: 200)
        #expect(view.place(CGRect(x: 20, y: 20, width: 80, height: 80)) == CGRect(x: 0, y: 8, width: 8, height: 8))
        #expect(view.place(CGRect(x: 0, y: 0, width: 40, height: 40)).isEmpty)
    }

    /// On every display Kesit was tried on, and the smallest a Mac has: inside the screen and never over the place it shows.
    @Test func itNeverCoversThePlace() {
        let size = CGSize(width: 140, height: 224), gap: CGFloat = 18
        for screen in [CGSize(width: 1024, height: 640), CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 1440, height: 2560), CGSize(width: 3440, height: 1440)] {
            let bounds = CGRect(origin: .zero, size: screen)
            for x in stride(from: 0, through: screen.width, by: screen.width / 32) {
                for y in stride(from: 0, through: screen.height, by: screen.height / 32) {
                    let point = CGPoint(x: x, y: y)
                    for corner in [nil, CGPoint(x: 0, y: 0), CGPoint(x: screen.width, y: screen.height), CGPoint(x: screen.width / 2, y: screen.height / 2)] as [CGPoint?] {
                        let frame = CGRect(origin: Geometry.beside(point, size: size, bounds: bounds, from: corner, gap: gap), size: size)
                        #expect(bounds.contains(frame) && !frame.intersects(CGRect(origin: point, size: .zero).insetBy(dx: -gap + 0.5, dy: -gap + 0.5)))
                    }
                }
            }
        }
    }

    /// With room on every side it stands outside of the area, so that nothing of what is being chosen is hidden.
    @Test func itStandsOutsideTheArea() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982), size = CGSize(width: 140, height: 224), corner = CGPoint(x: 756, y: 491)
        for end in [CGPoint(x: 1000, y: 700), CGPoint(x: 500, y: 700), CGPoint(x: 500, y: 300), CGPoint(x: 1000, y: 300)] {
            let frame = CGRect(origin: Geometry.beside(end, size: size, bounds: bounds, from: corner), size: size)
            #expect(!frame.intersects(Geometry.rect(from: corner, to: end)))
        }
        // Before there is an area: to the lower right, as the words beside the pointer always were.
        let frame = CGRect(origin: Geometry.beside(corner, size: size, bounds: bounds), size: size)
        #expect(frame.minX > corner.x && frame.maxY < corner.y)
    }
}
