import CoreGraphics
import Testing
@testable import KesitCore

@Suite struct GeometryTests {
    /// Displays of several kinds, among them one turned upright: points, and the pixels a capture of each has.
    static let displays: [(points: CGSize, width: Int, height: Int)] = [
        (CGSize(width: 1512, height: 982), 3024, 1964),
        (CGSize(width: 1080, height: 1920), 2160, 3840),
        (CGSize(width: 2560, height: 1440), 2560, 1440),
        (CGSize(width: 1920, height: 1080), 1920, 1080),
    ]

    @Test(arguments: displays) func wholeScreenIsEveryPixel(display: (points: CGSize, width: Int, height: Int)) {
        let rect = Geometry.pixelRect(CGRect(origin: .zero, size: display.points), viewSize: display.points,
                                      imageWidth: display.width, imageHeight: display.height)
        #expect(rect == CGRect(x: 0, y: 0, width: display.width, height: display.height))
    }

    @Test func selectionCountsFromTheTopInPixels() {
        // 100 points from the left and 50 from the top of the Retina display, 200 × 80 points.
        let size = CGSize(width: 1512, height: 982)
        let rect = Geometry.pixelRect(CGRect(x: 100, y: 982 - 50 - 80, width: 200, height: 80), viewSize: size, imageWidth: 3024, imageHeight: 1964)
        #expect(rect == CGRect(x: 200, y: 100, width: 400, height: 160))
        let plain = CGSize(width: 3440, height: 1440)
        #expect(Geometry.pixelRect(CGRect(x: 100, y: 1440 - 50 - 80, width: 200, height: 80), viewSize: plain, imageWidth: 3440, imageHeight: 1440)
            == CGRect(x: 100, y: 50, width: 200, height: 80))
    }

    @Test func selectionLandsOnWholePixelsInsideTheImage() {
        let size = CGSize(width: 1512, height: 982)
        let rect = Geometry.pixelRect(CGRect(x: -20, y: -20, width: 1600.3, height: 40.26), viewSize: size, imageWidth: 3024, imageHeight: 1964)
        #expect(rect == rect.integral)
        #expect(rect.minX == 0 && rect.maxX == 3024 && rect.maxY == 1964)
    }

    @Test func dragsInAnyDirection() {
        let rect = CGRect(x: 10, y: 20, width: 30, height: 40)
        #expect(Geometry.rect(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 40, y: 60)) == rect)
        #expect(Geometry.rect(from: CGPoint(x: 40, y: 20), to: CGPoint(x: 10, y: 60)) == rect)
    }

    @Test func labelStaysOnScreen() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982), size = CGSize(width: 110, height: 24)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 1512, y: 0), CGPoint(x: 0, y: 982), CGPoint(x: 1512, y: 982), CGPoint(x: 700, y: 500)] {
            let frame = CGRect(origin: Geometry.labelOrigin(pointer: point, size: size, bounds: bounds), size: size)
            #expect(bounds.contains(frame))
            #expect(!frame.contains(point))
        }
    }

    @Test func drawingStaysWhereItWasCaptured() {
        let layout = Geometry.editorLayout(imageSize: CGSize(width: 400, height: 300), origin: CGPoint(x: 500, y: 400),
                                           screen: CGSize(width: 1512, height: 982), toolbar: CGSize(width: 420, height: 44))
        #expect(layout.fit == 1)
        #expect(layout.image == CGRect(x: 500, y: 400, width: 400, height: 300))
        #expect(layout.toolbar.maxY == 388)
    }

    @Test func toolbarIsAlwaysOnScreenAndOffThePicture() {
        let screen = CGSize(width: 1512, height: 982), bar = CGSize(width: 420, height: 44)
        for origin in [CGPoint(x: 0, y: 0), CGPoint(x: 1400, y: 0), CGPoint(x: 1400, y: 900), CGPoint(x: 0, y: 900)] {
            let layout = Geometry.editorLayout(imageSize: CGSize(width: 100, height: 60), origin: origin, screen: screen, toolbar: bar)
            #expect(CGRect(origin: .zero, size: screen).contains(layout.toolbar))
            #expect(!layout.toolbar.intersects(layout.image))
        }
    }

    @Test func fullScreenShrinksForTheToolbar() {
        for display in Self.displays {
            let layout = Geometry.editorLayout(imageSize: display.points, origin: .zero, screen: display.points, toolbar: CGSize(width: 420, height: 44))
            #expect(layout.fit < 1)
            #expect(CGRect(origin: .zero, size: display.points).contains(layout.image))
            #expect(CGRect(origin: .zero, size: display.points).contains(layout.toolbar))
            #expect(!layout.toolbar.intersects(layout.image))
        }
    }

    @Test func tallSelectionKeepsTheToolbarOnScreen() {
        // As tall as the room above the toolbar's margins, but placed so that neither side has space.
        let screen = CGSize(width: 1512, height: 982)
        let layout = Geometry.editorLayout(imageSize: CGSize(width: 300, height: 870), origin: CGPoint(x: 10, y: 50), screen: screen, toolbar: CGSize(width: 420, height: 44))
        #expect(CGRect(origin: .zero, size: screen).contains(layout.toolbar))
    }

    /// An area with odd sides was squeezed into even ones, and the writing in it turned soft.
    @Test func aVideosPixelsAreTheScreens() {
        for (area, scale) in [(CGRect(x: 10, y: 20, width: 641, height: 481), 1.0), (CGRect(x: 10.5, y: 3.5, width: 320.5, height: 200), 2), (CGRect(x: 7.3, y: 9.8, width: 100.4, height: 51.1), 1),
                              (CGRect(x: 0, y: 0, width: 3440, height: 1440), 1)] {
            let made = Geometry.videoArea(area, scale: scale)
            #expect(made.width % 2 == 0 && made.height % 2 == 0)
            #expect(made.area.width * scale == CGFloat(made.width) && made.area.height * scale == CGFloat(made.height))
            #expect((made.area.minX * scale).rounded() == made.area.minX * scale && (made.area.minY * scale).rounded() == made.area.minY * scale)
            #expect(abs(made.area.minX - area.minX) <= 1 && abs(made.area.maxX - area.maxX) <= 2 && abs(made.area.maxY - area.maxY) <= 2)
        }
        // Too large for H.264: all of it is recorded, only smaller.
        let tall = Geometry.videoArea(CGRect(x: 0, y: 0, width: 1440, height: 2560), scale: 2)
        #expect(tall.area == CGRect(x: 0, y: 0, width: 1440, height: 2560) && tall.width == 2304 && tall.height == 4096)
    }

    @Test func videoSizesFitH264() {
        for display in Self.displays {
            let size = Geometry.videoSize(pixelWidth: display.width, pixelHeight: display.height)
            #expect(size.width % 2 == 0 && size.height % 2 == 0)
            #expect(max(size.width, size.height) <= 4096 && size.width * size.height <= 36_864 * 256)
            let ratio = Double(size.width) / Double(size.height), original = Double(display.width) / Double(display.height)
            #expect(abs(ratio - original) < 0.01)
        }
        #expect(Geometry.videoSize(pixelWidth: 3440, pixelHeight: 1440) == (3440, 1440))
        #expect(Geometry.videoSize(pixelWidth: 641, pixelHeight: 481) == (640, 480))
        #expect(Geometry.videoSize(pixelWidth: 1, pixelHeight: 1) == (2, 2))
    }
}

/// An open selection closes only for a layout that differs: macOS also sends its notice when the Dock grows or an HDR
/// display changes its brightness range.
@Suite struct ScreenLayoutTests {
    let laptop = ScreenLayout.Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    let wide = ScreenLayout.Display(id: 2, frame: CGRect(x: 1512, y: -200, width: 3840, height: 1600), scale: 1)

    @Test func theSameDisplaysAreTheSameLayout() {
        #expect(ScreenLayout([laptop, wide]) == ScreenLayout([wide, laptop]))
    }

    @Test func whatMovesASelectionIsAnotherLayout() {
        var moved = wide, denser = wide, smaller = wide, other = wide
        moved.frame.origin.y = 0
        denser.scale = 2
        smaller.frame.size.width = 2560
        other.id = 5
        for changed in [moved, denser, smaller, other] { #expect(ScreenLayout([laptop, changed]) != ScreenLayout([laptop, wide])) }
        #expect(ScreenLayout([laptop]) != ScreenLayout([laptop, wide]))
    }
}

@Suite struct PickedWindowTests {
    private struct Window: PickableWindow {
        let name: String
        let frame: CGRect
    }

    /// A full-screen window on the laptop, a small one before it, and one on a display above whose lower edge is the
    /// laptop's upper one.
    private let windows = [Window(name: "small", frame: CGRect(x: 100, y: 100, width: 300, height: 200)),
                           Window(name: "above", frame: CGRect(x: 0, y: 982, width: 1920, height: 1080)),
                           Window(name: "full", frame: CGRect(x: 0, y: 0, width: 1512, height: 982))]

    @Test(arguments: [(CGPoint(x: 200, y: 200), "small"), (CGPoint(x: 600, y: 500), "full"), (CGPoint(x: 700, y: 982), "full"),
                      (CGPoint(x: 700, y: 983), "above"), (CGPoint(x: 0, y: 1), "full"), (CGPoint(x: 100, y: 300), "small"), (CGPoint(x: 200, y: 100), "full")])
    func theOneUnderThePointer(at point: CGPoint, name: String) { #expect(windows.under(point)?.name == name) }

    @Test func nothingBesideThem() { #expect(windows.under(CGPoint(x: 1600, y: 300)) == nil) }
}
