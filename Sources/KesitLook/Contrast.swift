import AppKit

/// How well one color is told from another, as WCAG counts it: 1 is not at all, 21 is black on white. Text needs 4.5, a mark 3.
public enum Contrast {
    public static let text = 4.5, mark = 3.0

    public static func ratio(_ one: NSColor, _ other: NSColor) -> Double {
        let pair = [luminance(one), luminance(other)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    /// What is seen where a color that lets some light through lies over another.
    public static func over(_ top: NSColor, _ ground: NSColor) -> NSColor {
        let (a, b) = (parts(top), parts(ground))
        func mix(_ x: Double, _ y: Double) -> Double { x * a.alpha + y * (1 - a.alpha) }
        return NSColor(srgbRed: mix(a.red, b.red), green: mix(a.green, b.green), blue: mix(a.blue, b.blue), alpha: 1)
    }

    /// White where that is enough, or black: a person may have chosen yellow as their Mac's color. One of the two always is.
    public static func ink(on ground: NSColor, needs: Double = text) -> NSColor { ratio(.white, ground) >= needs ? .white : .black }

    private static func parts(_ color: NSColor) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        guard let color = color.usingColorSpace(.sRGB) else { return (0, 0, 0, 1) }
        return (color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
    }

    private static func luminance(_ color: NSColor) -> Double {
        let parts = parts(color)
        func light(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * light(parts.red) + 0.7152 * light(parts.green) + 0.0722 * light(parts.blue)
    }
}
