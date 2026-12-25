import CoreGraphics
import Foundation

/// The pointers a film shows, drawn large so they stay sharp however much they are enlarged. The arrow is drawn here; the
/// hand and the text beam come from macOS's own drawings, read where they are.
enum PointerPictures {
    struct Picture {
        let image: CGImage
        /// Size in points at normal size, with the room for the shadow.
        let size: CGSize
        /// The tip, in points from the top left of that size.
        let tip: CGPoint
    }

    static let detail: CGFloat = 16

    static func picture(_ shape: PointerTrack.Shape) -> Picture {
        switch shape {
        case .arrow: arrow
        case .hand: system("pointinghand", hot: CGPoint(x: 13, y: 8)) ?? arrow
        case .text: system("ibeamvertical", hot: CGPoint(x: 8, y: 8)) ?? arrow
        }
    }

    static let arrow: Picture = {
        // The tip at the origin, in points, y downwards.
        let outline = CGMutablePath()
        outline.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 16.2), CGPoint(x: 3.75, y: 12.75), CGPoint(x: 6.35, y: 18.75), CGPoint(x: 9.15, y: 17.55),
                                   CGPoint(x: 6.6, y: 11.75), CGPoint(x: 11.6, y: 11.75)])
        outline.closeSubpath()
        return drawn(size: CGSize(width: 20, height: 28), tip: CGPoint(x: 4, y: 4)) { context in
            context.translateBy(x: 4, y: 4)
            context.setLineJoin(.round)
            context.setLineWidth(2.5)
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.addPath(outline)
            context.drawPath(using: .fillStroke)
            context.setFillColor(CGColor(gray: 0.04, alpha: 1))
            context.addPath(outline)
            context.fillPath()
        }
    }()

    private static func system(_ name: String, hot: CGPoint) -> Picture? {
        let folder = "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors/\(name)"
        guard let document = CGPDFDocument(URL(fileURLWithPath: folder + "/cursor.pdf") as CFURL), let page = document.page(at: 1) else { return nil }
        let info = NSDictionary(contentsOfFile: folder + "/info.plist"), box = page.getBoxRect(.mediaBox), room: CGFloat = 4
        guard box.width > 1, box.height > 1, box.width < 200, box.height < 200 else { return nil }
        let tip = CGPoint(x: (info?["hotx"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? hot.x, y: (info?["hoty"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? hot.y)
        return drawn(size: CGSize(width: box.width + 2 * room, height: box.height + 2 * room), tip: CGPoint(x: tip.x + room, y: tip.y + room), hasShadow: false) { context in
            context.translateBy(x: room - box.minX, y: room + box.maxY)
            context.scaleBy(x: 1, y: -1)
            context.drawPDFPage(page)
        }
    }

    /// Draws in points with y downwards.
    private static func drawn(size: CGSize, tip: CGPoint, hasShadow: Bool = true, _ draw: (CGContext) -> Void) -> Picture {
        let width = Int(size.width * detail), height = Int(size.height * detail)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        if hasShadow { context.setShadow(offset: CGSize(width: 0, height: -1.1 * detail), blur: 2.6 * detail, color: CGColor(gray: 0, alpha: 0.38)) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: detail, y: -detail)
        draw(context)
        context.endTransparencyLayer()
        return Picture(image: context.makeImage()!, size: size, tip: tip)
    }
}
