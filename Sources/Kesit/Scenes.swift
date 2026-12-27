import AppKit
import KesitCore

/// `-Sahneler <script> -Olcek <pixels per point>`: draws Kesit at work, one picture for each line of the script, for the
/// pages and the film about it. The views are the app's own, the desktop is made up, and nothing opens on the screen.
///
/// A line is JSON. Places are in points from the bottom left of the desktop, except the marks of a drawing, which count from
/// the top left of the area drawn on.
@MainActor
enum Scenes {
    private struct Scene: Decodable {
        struct Select: Decodable {
            var hint: String
            var rect: [Double]?
            var pointer: [Double]?
        }

        struct Draw: Decodable {
            var area: [Double]
            var tool: Int?
            var marks: [Stroke]
        }

        /// One of these.
        struct Stroke: Decodable {
            var arrow: [Double]?
            var box: [Double]?
            var pen: [Double]?
            var text: String?
            var at: [Double]?
            var highlight: [Double]?
            var blur: [Double]?

            func mark(_ scale: CGFloat) -> Mark? {
                func pixels(_ numbers: [Double]) -> CGRect { Scenes.rect(numbers.map { $0 * scale }) }
                func pixel(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
                if let way = arrow { return .arrow(from: pixel(way[0], way[1]), to: pixel(way[2], way[3])) }
                if let box { return .box(pixels(box)) }
                if let line = pen { return .pen(stride(from: 0, to: line.count - 1, by: 2).map { pixel(line[$0], line[$0 + 1]) }) }
                if let text, let at { return .text(text, at: pixel(at[0], at[1])) }
                if let area = highlight { return .highlight(pixels(area)) }
                return blur.map { .blur(pixels($0), seed: 7) }
            }
        }

        struct Card: Decodable {
            var kind: String
            var area: [Double]?
            var lines: String?
            /// What was drawn on it.
            var marks: [Stroke]?
            /// 0 is below the screen, 1 in its place.
            var rise: Double?
        }

        var file: String
        var size: [Double]
        /// Seconds of a recording that runs, for the menu bar.
        var clock: Double?
        /// The area it records.
        var recording: [Double]?
        var select: Select?
        var draw: Draw?
        var card: Card?
        var pointer: [Double]?
    }

    static func draw(_ script: URL, scale: CGFloat) {
        guard let text = try? String(contentsOf: script, encoding: .utf8) else { return print("HATA: \(script.path)") }
        let folder = script.deletingLastPathComponent()
        for line in text.split(separator: "\n") {
            autoreleasepool {
                do { try draw(JSONDecoder().decode(Scene.self, from: Data(line.utf8)), scale: scale, in: folder) } catch { print("HATA: \(error) \(line)") }
            }
        }
    }

    private static var desktops: [String: (image: CGImage, frozen: FrozenScreen)] = [:]

    private static func desktop(_ size: CGSize, _ scale: CGFloat, _ clock: Double?) -> (image: CGImage, frozen: FrozenScreen) {
        let name = "\(size) \(clock.map { "\(Int($0))" } ?? "")"
        if let known = desktops[name] { return known }
        let image = Snapshots.desktop(size: size, scale: scale, clock: clock), made = (image, Snapshots.frozen(image))
        desktops[name] = made
        return made
    }

    private nonisolated static func rect(_ numbers: [Double]) -> CGRect { CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) }
    private static func point(_ numbers: [Double]) -> CGPoint { CGPoint(x: numbers[0], y: numbers[1]) }

    private static func draw(_ scene: Scene, scale: CGFloat, in folder: URL) throws {
        let size = CGSize(width: scene.size[0], height: scene.size[1]), (image, frozen) = desktop(size, scale, scene.clock)
        /// A part of the desktop, as a capture of it.
        func part(_ area: CGRect) -> CGImage? {
            Bitmap.crop(image, to: CGRect(x: area.minX * scale, y: (size.height - area.maxY) * scale, width: area.width * scale, height: area.height * scale).integral)
        }
        let all = NSView(frame: CGRect(origin: .zero, size: size))
        if let select = scene.select {
            let hints = ["copy": L.hintCopy, "save": L.hintSave, "text": L.hintText, "video": L.hintVideo, "film": L.hintFilm]
            let view = SelectionView(size: size, scale: scale, frozen: frozen, hint: hints[select.hint] ?? "")
            if var area = select.rect.map(rect) {
                if ["video", "film"].contains(select.hint) {
                    // As the selection for a video does it, from the upper left corner.
                    let end = Geometry.evened(CGPoint(x: area.maxX, y: area.minY), from: CGPoint(x: area.minX, y: area.maxY), scale: scale)
                    area = Geometry.rect(from: CGPoint(x: area.minX, y: area.maxY), to: end)
                }
                view.showSelection(area)
            } else if let pointer = select.pointer { view.pointerMoved(to: point(pointer), inside: true) }
            all.addSubview(view)
        }
        if let drawing = scene.draw, let picture = part(rect(drawing.area)) {
            let area = rect(drawing.area), view = EditorView(size: size, image: picture, scale: scale, origin: area.origin)
            view.addToolbar()
            if let tool = drawing.tool, Tool.allCases.indices.contains(tool) { view.canvas.tool = Tool.allCases[tool] }
            view.canvas.add(drawing.marks.compactMap { $0.mark(scale) })
            all.addSubview(view)
        }
        if let area = scene.recording {
            let frame = NSView(frame: rect(area).insetBy(dx: -3, dy: -3))
            frame.wantsLayer = true
            frame.layer?.borderWidth = 3
            frame.layer?.borderColor = NSColor.systemRed.cgColor
            all.addSubview(frame)
        }
        if let card = scene.card {
            var whole = card.area.flatMap { part(rect($0)) }
            if let marks = card.marks, let image = whole {
                var renderer = Renderer(image: image, scale: scale)
                whole = renderer.flattened(marks.compactMap { $0.mark(scale) })
            }
            let picture = whole.flatMap { PNG.thumbnail($0, side: 416) }
            let content: PreviewPanel.Content = switch card.kind {
            case "text": .init(text: card.lines, title: L.textCopied(lines: card.lines?.split(separator: "\n").count ?? 0, links: 0), detail: L.pasteText)
            case "video": .init(picture: picture, title: L.videoSaved, detail: L.previewOpen, file: folder)
            case "saved": .init(picture: picture, title: L.saved, detail: L.previewDraw, file: folder)
            default: .init(picture: picture, title: L.copied, detail: L.previewDraw, file: folder)
            }
            let view = PreviewView(content: content, hasTextButton: card.kind == "copied" || card.kind == "saved")
            let place = Geometry.previewFrame(size: view.frame.size, visibleFrame: CGRect(origin: .zero, size: size))
            view.setFrameOrigin(CGPoint(x: place.minX, y: place.minY - (1 - (card.rise ?? 1)) * (view.frame.height + 40)))
            all.addSubview(view)
        }
        if let at = scene.pointer {
            // As large as the system draws it, twice, so that it is seen in a small picture of the whole screen.
            let cursor = NSCursor.arrow, shape = CGSize(width: cursor.image.size.width * 1.6, height: cursor.image.size.height * 1.6)
            let view = NSImageView(image: cursor.image)
            view.imageScaling = .scaleProportionallyUpOrDown
            view.frame = CGRect(x: at[0] - cursor.hotSpot.x * 1.6, y: at[1] - shape.height + cursor.hotSpot.y * 1.6, width: shape.width, height: shape.height)
            all.addSubview(view)
        }
        let backdrop = NSColor(patternImage: NSImage(cgImage: image, size: size))
        let data = Snapshots.drawn(all, scale: scale, backdrop: backdrop)?.representation(using: scene.file.hasSuffix(".png") ? .png : .jpeg, properties: [.compressionFactor: 0.95])
        try data?.write(to: folder.appendingPathComponent(scene.file))
    }
}
