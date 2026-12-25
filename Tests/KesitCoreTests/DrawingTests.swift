import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import KesitCore

/// Pictures made here; nothing from anyone's screen.
enum Fixture {
    static func image(width: Int, height: Int, space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
                      _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let c = color(x, y), at = y * width * 4 + x * 4
                data[at] = c.2; data[at + 1] = c.1; data[at + 2] = c.0; data[at + 3] = 255
            }
        }
        return context.makeImage()!
    }

    /// Red, green, blue, alpha of each pixel, top row first.
    static func pixels(_ image: CGImage) -> [[UInt8]] {
        let context = Bitmap.context(width: image.width, height: image.height, like: image)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<image.width * image.height).map { index in
            let at = index / image.width * context.bytesPerRow + index % image.width * 4
            return [data[at + 2], data[at + 1], data[at], data[at + 3]]
        }
    }
}

@Suite struct DrawingTests {
    @Test func undoAndRedo() {
        var drawing = Drawing()
        #expect(!drawing.canUndo && !drawing.undo())
        drawing.add(.box(CGRect(x: 0, y: 0, width: 10, height: 10)))
        drawing.add(.pen([.zero, CGPoint(x: 5, y: 5)]))
        drawing.undo()
        #expect(drawing.marks.count == 1 && drawing.canRedo)
        drawing.redo()
        #expect(drawing.marks.count == 2)
        drawing.undo()
        drawing.add(.highlight(CGRect(x: 0, y: 0, width: 10, height: 10)))
        #expect(!drawing.canRedo)
    }

    @Test func clicksLeaveNoMark() {
        #expect(Mark.arrow(from: .zero, to: CGPoint(x: 3, y: 0)).isEmpty(scale: 1))
        #expect(!Mark.arrow(from: .zero, to: CGPoint(x: 30, y: 0)).isEmpty(scale: 2))
        #expect(Mark.box(CGRect(x: 0, y: 0, width: 100, height: 2)).isEmpty(scale: 1))
        #expect(Mark.text(" \n", at: .zero).isEmpty(scale: 1))
    }

    @Test func plainCaptureIsUnchanged() {
        let image = Fixture.image(width: 40, height: 30) { x, y in (UInt8(x * 6), UInt8(y * 8), 90) }
        var renderer = Renderer(image: image, scale: 1)
        #expect(Fixture.pixels(renderer.flattened([])!) == Fixture.pixels(image))
    }

    @Test func marksLandWhereTheyWereDrawn() {
        let image = Fixture.image(width: 200, height: 100) { _, _ in (255, 255, 255) }
        var renderer = Renderer(image: image, scale: 1)
        // A box near the top left corner: red on its top edge, untouched in the bottom half.
        let pixels = Fixture.pixels(renderer.flattened([.box(CGRect(x: 20, y: 10, width: 60, height: 30))])!)
        #expect(pixels[10 * 200 + 50][1] < 120)
        #expect(pixels[25 * 200 + 50] == [255, 255, 255, 255])
        #expect(pixels[80 * 200 + 50] == [255, 255, 255, 255])
    }

    @Test func textIsUprightAndAtItsPlace() {
        let image = Fixture.image(width: 200, height: 100) { _, _ in (0, 0, 0) }
        var renderer = Renderer(image: image, scale: 1)
        // An L has its foot at the bottom: more ink in the lower third than in the upper one.
        let pixels = Fixture.pixels(renderer.flattened([.text("L", at: CGPoint(x: 20, y: 10))])!)
        func ink(_ rows: Range<Int>) -> Int { rows.reduce(0) { sum, y in sum + (0..<200).filter { pixels[y * 200 + $0][0] > 128 }.count } }
        #expect(ink(10..<18) < ink(22..<34))
        #expect(ink(50..<100) == 0)
    }

    /// Rows of a text drawn on black, from the top: how many of its lines have ink, and whether any touches the right edge.
    private func lines(_ text: String, at origin: CGPoint, width: Int = 240, height: Int = 200, scale: CGFloat = 1) -> (count: Int, touchesEdge: Bool) {
        var renderer = Renderer(image: Fixture.image(width: width, height: height) { _, _ in (0, 0, 0) }, scale: scale)
        let pixels = Fixture.pixels(renderer.flattened([.text(text, at: origin)])!), step = Int(Renderer.lineHeight(scale: scale))
        func ink(_ rows: Range<Int>, _ columns: Range<Int>) -> Bool { rows.contains { y in y < height && columns.contains { pixels[y * width + $0][0] > 128 } } }
        // The middle of each line, where the letters above and below don't reach.
        let count = (0..<height / step).filter { index in
            let top = Int(origin.y) + index * step
            return ink(top + step / 2..<top + step * 3 / 4, 0..<width)
        }.count
        return (count, ink(0..<height, width - 1..<width))
    }

    /// While it is typed a long text goes on in the next line; it was saved as one line cut off at the picture's edge.
    @Test func longTextStaysOnThePicture() {
        for scale in [1.0, 2.0] {
            let long = lines("Bu düğme yanlış yerde duruyor", at: CGPoint(x: 100 * scale, y: 10), width: Int(240 * scale), height: Int(200 * scale), scale: scale)
            #expect(long.count == 3 || long.count == 4)
            #expect(!long.touchesEdge)
        }
        #expect(lines("Kısa", at: CGPoint(x: 100, y: 10)).count == 1)
        // A word longer than the room is broken too, and nothing is lost.
        let renderer = Renderer(image: Fixture.image(width: 90, height: 90) { _, _ in (0, 0, 0) }, scale: 1)
        let word = "Kahramanmaraşlılaştıramadıklarımızdan"
        #expect(renderer.lines(of: word, from: 10).reduce(0) { $0 + CTLineGetStringRange($1).length } == word.utf16.count)
    }

    @Test func everyKindOfLineEndEndsALine() {
        for end in ["\n", "\r\n", "\r", "\u{2028}"] { #expect(lines("Aa\(end)Bb", at: CGPoint(x: 10, y: 10)).count == 2) }
        let renderer = Renderer(image: Fixture.image(width: 90, height: 90) { _, _ in (0, 0, 0) }, scale: 1)
        #expect(renderer.lines(of: "Aa\n\nBb", from: 0).count == 3 && renderer.lines(of: "", from: 0).count == 1)
    }

    @Test func textBegunAtAnEdgeMovesIn() {
        let renderer = Renderer(image: Fixture.image(width: 200, height: 100) { _, _ in (0, 0, 0) }, scale: 1), height = Renderer.lineHeight(scale: 1)
        #expect(renderer.fitted(CGPoint(x: 20, y: -9), for: "Aa") == CGPoint(x: 20, y: 0))
        #expect(renderer.fitted(CGPoint(x: 20, y: 95), for: "Aa") == CGPoint(x: 20, y: 100 - height))
        #expect(renderer.fitted(CGPoint(x: 20, y: 70), for: "Aa\nBb") == CGPoint(x: 20, y: 100 - 2 * height))
        #expect(renderer.fitted(CGPoint(x: 20, y: 30), for: "Aa") == CGPoint(x: 20, y: 30))
        // More lines than the picture is high: from the top.
        #expect(renderer.fitted(CGPoint(x: 20, y: 30), for: String(repeating: "a\n", count: 20)).y == 0)
    }

    /// The drawing view paints the marks over a picture shown by a layer; the file is painted in one go. Same pixels.
    @Test func marksOverThePictureLookLikeTheFile() {
        let image = Fixture.image(width: 200, height: 120) { x, y in (UInt8(x), UInt8(y * 2), 120) }
        let marks: [Mark] = [.box(CGRect(x: 20, y: 10, width: 60, height: 30)), .highlight(CGRect(x: 10, y: 60, width: 90, height: 20)),
                             .blur(CGRect(x: 100, y: 60, width: 80, height: 40), seed: 9), .arrow(from: CGPoint(x: 10, y: 110), to: CGPoint(x: 150, y: 20)),
                             .text("Aa", at: CGPoint(x: 120, y: 8))]
        var renderer = Renderer(image: image, scale: 1)
        let file = Fixture.pixels(renderer.flattened(marks)!)
        func layer(_ draw: (CGContext) -> Void) -> CGImage {
            let context = Bitmap.context(width: 200, height: 120, like: image)!
            context.translateBy(x: 0, y: 120)
            context.scaleBy(x: 1, y: -1)
            draw(context)
            return context.makeImage()!
        }
        let over = layer { renderer.drawMarks(marks, in: $0) }
        let both = Bitmap.context(width: 200, height: 120, like: image)!
        for part in [image, over] { both.draw(part, in: CGRect(x: 0, y: 0, width: 200, height: 120)) }
        let view = Fixture.pixels(both.makeImage()!)
        let far = zip(file, view).filter { a, b in zip(a, b).contains { abs(Int($0) - Int($1)) > 3 } }.count
        #expect(far == 0)
    }

    @Test func cropCopiesTheRightPixels() {
        let image = Fixture.image(width: 60, height: 40) { x, y in (UInt8(x), UInt8(y), 7) }
        let part = Bitmap.crop(image, to: CGRect(x: 10, y: 5, width: 20, height: 8))!
        #expect(part.width == 20 && part.height == 8)
        let pixels = Fixture.pixels(part)
        #expect(pixels[0] == [10, 5, 7, 255])
        #expect(pixels[7 * 20 + 19] == [29, 12, 7, 255])
        #expect(Bitmap.crop(image, to: CGRect(x: 0, y: 0, width: 0, height: 5)) == nil)
    }
}

@Suite struct FrozenScreenTests {
    /// Rows in a captured screen are longer than its pixels; the cut must follow the rows' real length.
    @Test func cutsFromMemoryWithPaddedRows() {
        let width = 30, height = 20, rowBytes = width * 4 + 24
        var memory = [UInt8](repeating: 99, count: rowBytes * height)
        for y in 0..<height { for x in 0..<width { memory.replaceSubrange(y * rowBytes + x * 4..<y * rowBytes + x * 4 + 4, with: [7, UInt8(y), UInt8(x), 255]) } }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func cut(_ rect: CGRect) -> CGImage? {
            memory.withUnsafeBytes { Bitmap.crop(base: $0.baseAddress!, bytesPerRow: rowBytes, width: width, height: height, space: space, to: rect) }
        }
        let part = cut(CGRect(x: 4, y: 6, width: 10, height: 5))!
        let pixels = Fixture.pixels(part)
        #expect(part.width == 10 && part.height == 5)
        #expect(pixels[0] == [4, 6, 7, 255] && pixels[49] == [13, 10, 7, 255])
        #expect(cut(CGRect(x: 25, y: 15, width: 50, height: 50))?.width == 5)
        #expect(cut(CGRect(x: 40, y: 0, width: 5, height: 5)) == nil)
    }
}

@Suite struct BlurTests {
    /// 8 × 3 cells of 16 × 16 pixels: an even count, so a checkerboard's average is exactly its middle gray.
    let area = CGRect(x: 16, y: 20, width: 128, height: 48)

    /// What is left under a blur: two pictures whose pixels differ everywhere but whose cells have the same averages come
    /// out identical. The result depends on the averages alone.
    @Test func onlyAveragesSurvive() {
        let checks = Fixture.image(width: 160, height: 90) { x, y in (x + y) % 2 == 0 ? (200, 200, 200) : (40, 40, 40) }
        let stripes = Fixture.image(width: 160, height: 90) { x, y in (x + y) % 2 == 0 ? (40, 40, 40) : (200, 200, 200) }
        let flat = Fixture.image(width: 160, height: 90) { _, _ in (120, 120, 120) }
        let mark = Mark.blur(area, seed: 42)
        let results = [checks, stripes, flat].map { image -> [[UInt8]] in
            var renderer = Renderer(image: image, scale: 1)
            let pixels = Fixture.pixels(renderer.flattened([mark])!)
            return (20..<68).flatMap { y in (16..<144).map { pixels[y * 160 + $0] } }
        }
        // Compared first, so that a failure doesn't print every pixel.
        let same = results[0] == results[1] && results[0] == results[2]
        #expect(same)
    }

    @Test func fewColorsAndNoOriginals() {
        let image = Fixture.image(width: 160, height: 90) { x, y in (x / 3 + y / 5) % 2 == 0 ? (255, 255, 255) : (0, 0, 0) }
        var renderer = Renderer(image: image, scale: 1)
        let before = Fixture.pixels(image), after = Fixture.pixels(renderer.flattened([.blur(area, seed: 1)])!)
        var untouched = 0
        for y in 0..<90 {
            for x in 0..<160 {
                let at = y * 160 + x
                if area.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) {
                    if after[at] == before[at] { untouched += 1 }
                } else {
                    #expect(after[at] == before[at])
                }
            }
        }
        #expect(untouched == 0)
        let cells = Blur.cells(of: image, area: area, scale: 1, seed: 1)!
        #expect(cells.width * cells.height <= 8 * 3)
    }

    @Test func largeLettersGetLargerCells() {
        #expect(Blur.cellSide(width: 300, height: 20, scale: 1) == 14)
        #expect(Blur.cellSide(width: 300, height: 90, scale: 1) == 30)
        #expect(Blur.cellSide(width: 900, height: 900, scale: 1) == 48)
        #expect(Blur.cellSide(width: 600, height: 40, scale: 2) == 28)
    }

    @Test func sameSeedSameBlur() {
        let image = Fixture.image(width: 100, height: 60) { x, _ in (UInt8(x), 0, 0) }
        let rect = CGRect(x: 0, y: 0, width: 100, height: 60)
        let a = Blur.cells(of: image, area: rect, scale: 1, seed: 5)!, b = Blur.cells(of: image, area: rect, scale: 1, seed: 5)!
        #expect(Fixture.pixels(a) == Fixture.pixels(b))
    }

    @Test func blurOutsideTheImageIsIgnored() {
        let image = Fixture.image(width: 50, height: 50) { _, _ in (10, 20, 30) }
        var renderer = Renderer(image: image, scale: 1)
        #expect(renderer.flattened([.blur(CGRect(x: 80, y: 80, width: 40, height: 40), seed: 1)]) != nil)
    }
}
