import AppKit
@preconcurrency import AVFoundation
import KesitWords
import SwiftUI

/// A made-up recording for checks and measurements: nothing of anyone's screen. Every picture carries its number as a row
/// of black and white squares, so a finished film can be asked which picture it shows.
public enum MadeUp {
    static let bits = 14

    /// Records `seconds` at 60 pictures a second and a pointer that wanders and clicks. Without the numbers it is a
    /// recording to look at: the page then answers the clicks.
    public static func record(_ project: FilmProject, seconds: Double, size: CGSize = CGSize(width: 3024, height: 1890), scale: Double = 2, isNumbered: Bool = true) async throws -> String {
        try FileManager.default.createDirectory(at: project.folder, withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: project.video, fileType: .mov), width = Int(size.width), height = Int(size.height), count = Int(seconds * 60)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: FilmRecorder.videoSettings(width: width, height: height))
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FilmExporter.Trouble.noVideo }
        writer.startSession(atSourceTime: .zero)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!, clicks = isNumbered ? [] : track(seconds: seconds).clicks.map { ($0.time + $0.end) / 2 }
        var shown = 0, page = page(width: width, height: height, scale: scale)
        for index in 0..<count {
            let clicked = clicks.count { $0 <= Double(index) / 60 }
            if clicked != shown { (shown, page) = (clicked, Self.page(width: width, height: height, scale: scale, clicks: clicked)) }
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
            guard let buffer = made else { throw FilmExporter.Trouble.noVideo }
            FilmExporter.tag(buffer)
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.draw(page, in: CGRect(origin: .zero, size: size))
            // The number, along the bottom of the picture.
            for bit in 0..<bits where isNumbered {
                context.setFillColor(CGColor(gray: index >> bit & 1 == 1 ? 1 : 0, alpha: 1))
                context.fill(square(bit, in: size))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            // A real recording's pictures come a little early or late.
            let trembling = index == 0 ? 0 : Double((index * 7919) % 11 - 5) / 5 * 0.003
            adaptor.append(buffer, withPresentationTime: CMTime(seconds: Double(index) / 60 + trembling, preferredTimescale: 600_000))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600_000))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FilmExporter.Trouble.noVideo }
        try project.save(FilmProject.Info(scale: scale))
        try project.save(track(seconds: seconds))
        return "\(count) kare, \(width) × \(height)"
    }

    /// Where the square of one bit lies, from the bottom left.
    static func square(_ bit: Int, in size: CGSize) -> CGRect {
        let side = size.width / CGFloat(bits + 2)
        return CGRect(x: side * CGFloat(bit + 1), y: size.height * 0.02, width: side, height: size.height * 0.05)
    }

    static func track(seconds: Double) -> PointerTrack {
        // From one place to the next in curves, resting at each, with the trembling of a hand.
        let places = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.234, y: 0.30), CGPoint(x: 0.234, y: 0.45), CGPoint(x: 0.78, y: 0.298), CGPoint(x: 0.744, y: 0.71), CGPoint(x: 0.20, y: 0.72)]
        var track = PointerTrack(), time = 0.0, index = 0
        while time < seconds {
            let from = places[index % places.count], to = places[(index + 1) % places.count], begin = time + 0.9, arrive = begin + 0.75
            for step in 0...Int(0.75 * 120) {
                let t = Double(step) / (0.75 * 120), soft = t * t * (3 - 2 * t), bow = sin(t * .pi) * 0.06
                track.samples.append(.init(time: begin + t * 0.75, x: from.x + (to.x - from.x) * soft + 0.0015 * sin(Double(step) * 1.7), y: from.y + (to.y - from.y) * soft - bow + 0.0015 * cos(Double(step) * 2.3),
                                           shape: t > 0.9 && index % 2 == 0 ? .hand : .arrow))
            }
            if arrive + 0.35 < seconds { track.clicks.append(.init(time: arrive + 0.35, x: to.x, y: to.y, end: arrive + 0.45)) }
            time = arrive + (index % 3 == 2 ? 3.2 : 0.8)
            index += 1
        }
        track.samples.removeAll { $0.time > seconds }
        track.samples.insert(.init(time: 0, x: 0.5, y: 0.5), at: 0)
        // The last place is the exact one of the click.
        for click in track.clicks { track.samples.append(.init(time: click.time, x: click.x, y: click.y, shape: track.shape(at: click.time))) }
        track.samples.sort { $0.time < $1.time }
        return track
    }

    /// Something like an app: a sidebar, a list, a button and a chart. `clicks`: how many of the track's clicks it has had;
    /// two of them tick a line, one adds a line and one marks a day.
    static func page(width: Int, height: Int, scale: Double, clicks: Int = 0) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.scaleBy(x: scale, y: scale)
        let size = CGSize(width: Double(width) / scale, height: Double(height) / scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor(white: 0.985, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: size.width * 0.18, height: size.height).fill()
        func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ points: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .init(white: 0.12, alpha: 1)) {
            (string as NSString).draw(at: CGPoint(x: size.width * x, y: size.height * (1 - y)), withAttributes: [.font: NSFont.systemFont(ofSize: points, weight: weight), .foregroundColor: color])
        }
        let today = Words.pick("Today", "Bugün")
        for (index, name) in [today, Words.pick("This week", "Bu hafta"), Words.pick("Beds", "Tarhlar"), Words.pick("Seeds", "Tohumlar"), Words.pick("Archive", "Arşiv")].enumerated() {
            text(name, 0.025, 0.12 + 0.05 * CGFloat(index), 14, index == 0 ? .semibold : .regular)
        }
        text(today, 0.22, 0.12, 30, .bold)
        var lines = [Words.pick("Water the tomatoes", "Domatesleri sula"), Words.pick("Sow the basil", "Fesleğen ek"), Words.pick("Order twelve pots", "On iki saksı sipariş et"),
                     Words.pick("Trim the roses", "Gülleri buda"), Words.pick("Move the lemon tree inside", "Limon ağacını içeri al"), Words.pick("Plan the raised bed", "Yüksek tarhı planla")]
        if clicks >= 3 { lines.append(Words.pick("Pick the strawberries", "Çilekleri topla")) }
        for (index, name) in lines.enumerated() {
            let y = 0.24 + 0.075 * CGFloat(index), box = CGRect(x: size.width * 0.22, y: size.height * (1 - y) - 6, width: size.width * 0.34, height: 42)
            let isDone = index == 1 && clicks >= 1 || index == 3 && clicks >= 2, ring = NSBezierPath(ovalIn: CGRect(x: box.minX + 12, y: box.midY - 8, width: 16, height: 16))
            NSColor.white.setFill()
            NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
            NSColor(white: 0.88, alpha: 1).setStroke()
            NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).stroke()
            NSColor(srgbRed: 0.20, green: 0.62, blue: 0.36, alpha: 1).setFill()
            NSColor(white: 0.70, alpha: 1).setStroke()
            if isDone { ring.fill() } else { ring.stroke() }
            text(name, 0.25, y - 6 / size.height, 15, .regular, isDone ? .init(white: 0.55, alpha: 1) : .init(white: 0.12, alpha: 1))
        }
        NSColor(srgbRed: 0.16, green: 0.42, blue: 0.94, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: size.width * 0.70, y: size.height * 0.68, width: size.width * 0.16, height: 44), xRadius: 10, yRadius: 10).fill()
        text(Words.pick("New task", "Yeni görev"), 0.745, 0.32 - 12 / size.height, 16, .semibold, .white)
        for index in 0..<7 {
            let tall = [0.10, 0.18, 0.14, 0.26, 0.21, 0.30, 0.24][index] * size.height
            (index == 2 && clicks >= 4 ? NSColor(srgbRed: 0.98, green: 0.55, blue: 0.20, alpha: 1) : NSColor(srgbRed: 0.45, green: 0.38, blue: 0.90, alpha: 1)).setFill()
            NSBezierPath(roundedRect: CGRect(x: size.width * (0.64 + 0.045 * CGFloat(index)), y: size.height * 0.22, width: size.width * 0.028, height: tall), xRadius: 5, yRadius: 5).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }
}

/// Counts a finished film's pictures: how many there are, whether they follow each other evenly, and, for a made-up
/// recording, which of its pictures each one shows.
public struct FilmCount: CustomStringConvertible, Sendable {
    public var frames = 0
    /// Longest and shortest time between two pictures, in seconds.
    public var longest = 0.0
    public var shortest = Double.infinity
    /// Pictures exactly like the one before.
    public var alike = 0
    public var length = 0.0
    public var hasSound = false
    public var size = CGSize.zero
    /// The numbers read from a made-up recording.
    public var numbers: [Int] = []

    public var description: String {
        String(format: "kare %d, süre %.3f sn, aralık en kısa %.2f ms en uzun %.2f ms, öncekinin aynısı %d, %d × %d, ses %@", frames, length, shortest * 1000, longest * 1000, alike, Int(size.width), Int(size.height), hasSound ? "var" : "yok")
    }

    /// Colors in the film's first picture, 0…255.
    static func colors(_ file: URL, at places: [CGPoint]) async throws -> [SIMD3<Int>] {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw FilmExporter.Trouble.noVideo }
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading(), let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) else { throw FilmExporter.Trouble.noVideo }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        return places.map { place in
            let pixel = (CVPixelBufferGetBaseAddress(buffer)! + Int(place.y) * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt8.self) + Int(place.x) * 4
            return SIMD3(Int(pixel[2]), Int(pixel[1]), Int(pixel[0]))
        }
    }

    /// `places`: where to read a made-up recording's number, for each picture of the film; from its top left.
    public static func count(_ file: URL, places: ((Int, CGSize) -> [CGPoint])? = nil) async throws -> FilmCount {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw FilmExporter.Trouble.noVideo }
        var count = FilmCount()
        count.length = try await asset.load(.duration).seconds
        count.hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        count.size = try await track.load(.naturalSize)
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? FilmExporter.Trouble.noVideo }
        var last: (time: Double, sum: UInt64)?
        while let sample = output.copyNextSampleBuffer() {
            autoreleasepool {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let base = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer), width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
                // Every seventh pixel of every third row is enough to tell two pictures apart.
                var sum: UInt64 = 1_469_598_103_934_665_603
                for y in Swift.stride(from: 0, to: height, by: 3) {
                    let row = (base + y * stride).assumingMemoryBound(to: UInt32.self)
                    for x in Swift.stride(from: y % 7, to: width, by: 7) { sum = (sum ^ UInt64(row[x])) &* 1_099_511_628_211 }
                }
                if let last {
                    count.longest = max(count.longest, time - last.time)
                    count.shortest = min(count.shortest, time - last.time)
                    if last.sum == sum { count.alike += 1 }
                }
                last = (time, sum)
                if let places {
                    var number = 0
                    for (bit, place) in places(count.frames, CGSize(width: width, height: height)).enumerated() {
                        let x = max(0, min(width - 1, Int(place.x))), y = max(0, min(height - 1, Int(place.y)))
                        if (base + y * stride).assumingMemoryBound(to: UInt8.self)[x * 4 + 1] > 127 { number |= 1 << bit }
                    }
                    count.numbers.append(number)
                }
                count.frames += 1
            }
        }
        if reader.status == .failed { throw reader.error ?? FilmExporter.Trouble.noVideo }
        return count
    }
}

/// Draws the editor into PNG files without opening a window on the screen.
@MainActor
enum FilmSnapshots {
    static func draw(to folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = FilmProject(folder: folder.appendingPathComponent("ornek.\(FilmProject.ext)"))
        if !FileManager.default.fileExists(atPath: project.video.path) { _ = try await MadeUp.record(project, seconds: 12, size: CGSize(width: 3024, height: 1892), scale: 2, isNumbered: false) }
        // As a new recording opens, not as the drawings before this left it.
        try? FileManager.default.removeItem(at: project.folder.appendingPathComponent("duzen.json"))
        // Settings of its own: the look of the last film is kept for the next one, and the last one drawn here once became
        // how the person's next film began.
        let own = "com.kend.kesit.tanitim.gorunum", defaults = UserDefaults(suiteName: own) ?? .standard
        defaults.removePersistentDomain(forName: own)
        defer { defaults.removePersistentDomain(forName: own) }
        let model = try await FilmModel(project: project, defaults: defaults), renderer = try FilmRenderer(folder: project.folder)
        for _ in 0..<100 where model.strip.count < 14 { try await Task.sleep(for: .milliseconds(50)) }
        model.selected = nil
        try await editor(model, renderer, to: folder.appendingPathComponent("editor-1.png"))
        model.selected = model.edit.zooms.first?.id
        if let zoom = model.selectedZoom { model.seek(to: zoom.start + 1.2) }
        try await editor(model, renderer, to: folder.appendingPathComponent("editor-2-yakin.png"))
        model.selected = nil
        if let preset = FilmPreset.all.first(where: { $0.id == "iphone" }) { model.choose(preset) }
        try await editor(model, renderer, to: folder.appendingPathComponent("editor-3-iphone.png"))
        // Worked with the keys: the end of the first zoom is marked, on a light background; then without any zoom.
        if let id = model.edit.zooms.first?.id {
            (model.edit.format != FilmEdit().format ? FilmPreset.all.first { $0.format == FilmEdit().format } : nil).map(model.choose)
            model.change("arka") { $0.backdrop = BackdropChoice.all[7].backdrop }
            model.showsChosen = true
            model.choose(.zoomEnd(id))
        }
        try await editor(model, renderer, to: folder.appendingPathComponent("editor-4-klavye.png"))
        model.change("yok") { $0.zooms = [] }
        model.choose(.trimStart)
        try await editor(model, renderer, to: folder.appendingPathComponent("editor-5-yakinlasmasiz.png"))
        // The film itself in every shape, at rest and zoomed in.
        for (name, format, fills) in [("16x9", FilmFormat(width: 1920, height: 1080), false), ("9x16", .init(width: 1080, height: 1920), false), ("9x16-dolu", .init(width: 1080, height: 1920), true), ("1x1", .init(width: 1080, height: 1080), false)] {
            for time in [0.5, 2.6, 5.2] {
                var edit = project.firstEdit(duration: model.duration)
                (edit.format, edit.fills) = (format, fills)
                if let image = try await picture(FilmPlan(edit: edit, track: model.track, picture: model.pictureSize, scale: model.scale, duration: model.duration), renderer, project, at: time) {
                    try write(image, folder.appendingPathComponent("film-\(name)-\(Int(time * 10)).png"))
                }
            }
        }
    }

    /// One picture of the film, as the export would write it.
    static func picture(_ plan: FilmPlan, _ renderer: FilmRenderer, _ project: FilmProject, at time: Double) async throws -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: project.video))
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.zero, .zero)
        let source = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        let picture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: FilmRenderer.pixelFormat, width: source.width, height: source.height, mipmapped: false)
        let film = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: FilmRenderer.pixelFormat, width: Int(plan.layout.canvas.width), height: Int(plan.layout.canvas.height), mipmapped: false)
        film.usage = [.renderTarget, .shaderRead]
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let from = renderer.device.makeTexture(descriptor: picture), let to = renderer.device.makeTexture(descriptor: film), let commands = renderer.queue.makeCommandBuffer(),
              let read = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4, space: space, bitmapInfo: info),
              let written = CGContext(data: nil, width: film.width, height: film.height, bitsPerComponent: 8, bytesPerRow: film.width * 4, space: space, bitmapInfo: info) else { return nil }
        read.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        from.replace(region: MTLRegionMake2D(0, 0, source.width, source.height), mipmapLevel: 0, withBytes: read.data!, bytesPerRow: source.width * 4)
        renderer.draw(plan, at: time, picture: from, to: to, with: commands)
        commands.commit()
        await commands.completed()
        to.getBytes(written.data!, bytesPerRow: film.width * 4, from: MTLRegionMake2D(0, 0, film.width, film.height), mipmapLevel: 0)
        return written.makeImage()
    }

    private static func editor(_ model: FilmModel, _ renderer: FilmRenderer, to file: URL) async throws {
        let format = model.edit.format, factor = min(1660 / format.size.width, 1040 / format.size.height), canvas = CGSize(width: (format.size.width * factor).rounded(), height: (format.size.height * factor).rounded())
        let plan = FilmPlan(edit: model.edit, track: model.track, picture: model.pictureSize, scale: model.scale, duration: model.duration, canvas: canvas)
        let film = try await picture(plan, renderer, model.project, at: model.time)
        let still = AnyView(ZStack { Color(white: 0.075); if let film { Image(decorative: film, scale: 2) } })
        let view = NSHostingView(rootView: EditorView(model: model, preview: still)), frame = CGRect(x: 0, y: 0, width: 1180, height: 760)
        // A window that is made but never shown.
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        view.frame = frame
        window.contentView = view
        for _ in 0..<6 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: file)
    }

    private static func write(_ image: CGImage, _ file: URL) throws { try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file) }
}
