import CoreGraphics

/// A blur that can't simply be sharpened back. The hidden area is cut into a few large cells, and each cell keeps one number per
/// color: its average, rounded and nudged by noise. The picture shows those few colors stretched smoothly over the
/// area. Nothing else of the hidden pixels reaches the file, unlike a Gaussian blur, which can be sharpened again, or
/// a fine mosaic, whose text can be guessed by trying letters.
enum Blur {
    /// The side of a cell in pixels: at least 14 points, which covers a line of ordinary text whole, and more for a
    /// tall area, which may hold large letters.
    static func cellSide(width: Int, height: Int, scale: CGFloat) -> CGFloat {
        min(max(14 * scale, CGFloat(min(width, height)) / 3), 48 * scale)
    }

    static func cells(of image: CGImage, area: CGRect, scale: CGFloat, seed: UInt64) -> CGImage? {
        guard area.width >= 1, area.height >= 1, let part = image.cropping(to: area),
              let source = Bitmap.context(width: part.width, height: part.height, like: image) else { return nil }
        source.setBlendMode(.copy)
        source.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        guard let data = source.data else { return nil }
        let pixels = data.assumingMemoryBound(to: UInt8.self), rowBytes = source.bytesPerRow

        let side = cellSide(width: part.width, height: part.height, scale: scale)
        let columns = max(1, Int((CGFloat(part.width) / side).rounded())), rows = max(1, Int((CGFloat(part.height) / side).rounded()))
        guard let target = Bitmap.context(width: columns, height: rows, like: image), let out = target.data else { return nil }
        let cells = out.assumingMemoryBound(to: UInt8.self)
        var random = SplitMix(state: seed)
        for row in 0..<rows {
            let top = part.height * row / rows, bottom = max(top + 1, part.height * (row + 1) / rows)
            for column in 0..<columns {
                let left = part.width * column / columns, right = max(left + 1, part.width * (column + 1) / columns)
                var sums = (0, 0, 0, 0)
                for y in top..<bottom {
                    var pixel = pixels + y * rowBytes + left * 4
                    for _ in left..<right {
                        sums.0 += Int(pixel[0]); sums.1 += Int(pixel[1]); sums.2 += Int(pixel[2]); sums.3 += Int(pixel[3])
                        pixel += 4
                    }
                }
                let count = (bottom - top) * (right - left)
                let alpha = sums.3 / count
                // One nudge for all three colors, so gray stays gray.
                let noise = Int(random.next() % 13) - 6
                let cell = cells + row * target.bytesPerRow + column * 4
                func color(_ sum: Int) -> UInt8 { UInt8(min(max(sum / count / 4 * 4 + noise, 0), alpha)) }
                cell[0] = color(sums.0); cell[1] = color(sums.1); cell[2] = color(sums.2); cell[3] = UInt8(alpha)
            }
        }
        return target.makeImage()
    }
}

/// A small seeded generator, so a blur looks the same each time it is drawn.
struct SplitMix {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
