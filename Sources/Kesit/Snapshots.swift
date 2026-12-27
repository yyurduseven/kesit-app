import AppKit
import KesitCore
import KesitWords

/// A development aid: draws every view of the app into PNG files, over a made-up desktop, without opening a window on
/// the screen or looking at it. Run with Scripts/draw.
@MainActor
enum Snapshots {
    static func draw(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 1100, height: 700)
        let desktop = desktop(size: size, scale: 2), frozen = frozen(desktop)
        func save(_ view: NSView, _ name: String, dark: Bool = false, backdrop: NSColor? = nil) {
            Self.save(view, to: folder.appendingPathComponent(name + ".png"), dark: dark, backdrop: backdrop)
        }

        // Choosing.
        let hint = SelectionView(size: size, scale: 2, frozen: frozen, hint: L.hintSave)
        hint.pointerMoved(to: CGPoint(x: 520, y: 380), inside: true)
        save(hint, "01-secim-baslangic")
        let area = SelectionView(size: size, scale: 2, frozen: frozen, hint: L.hintCopy)
        area.showSelection(CGRect(x: 180, y: 220, width: 420, height: 260))
        save(area, "02-secim-alan")
        let corner = SelectionView(size: size, scale: 2, frozen: frozen, hint: L.hintCopy)
        corner.showSelection(CGRect(x: 700, y: 0, width: 400, height: 300))
        save(corner, "03-secim-kose")

        // Choosing with the keys: the crosshair, a corner just set, an area, and a window with its name.
        func keyed(_ hint: String, clickTakesAll: Bool = false, magnifies: Bool = true, at place: CGPoint, _ keys: [(code: Int, flags: NSEvent.ModifierFlags)]) -> SelectionView {
            let view = SelectionView(size: size, scale: 2, frozen: frozen, hint: hint, magnifies: magnifies)
            view.clickTakesAll = clickTakesAll
            view.pointer = { place }
            for one in keys { if let event = AccessChecks.key(one.code, "", one.flags) { view.keyDown(with: event) } }
            return view
        }
        let right: (Int, NSEvent.ModifierFlags) = (124, .option), down: (Int, NSEvent.ModifierFlags) = (125, .option), space: (Int, NSEvent.ModifierFlags) = (49, [])
        save(keyed(L.hintCopy, at: CGPoint(x: 130, y: 480), [right]), "40-secim-tusla-nisan")
        save(keyed(L.hintFilm, clickTakesAll: true, at: CGPoint(x: 930, y: 60), [right]), "41-secim-tusla-nisan-tanitim")
        save(keyed(L.hintCopy, at: CGPoint(x: 180, y: 480), [space]), "42-secim-tusla-kose")
        save(keyed(L.hintCopy, at: CGPoint(x: 180, y: 480), [space] + Array(repeating: right, count: 8) + Array(repeating: down, count: 5)), "43-secim-tusla-alan")
        // The magnifier: with an edge that the keys have just moved, in every corner of the screen, on a display with fewer
        // pixels, and turned off.
        let one: (Int, NSEvent.ModifierFlags) = (124, []), back: (Int, NSEvent.ModifierFlags) = (126, [])
        let made: [(Int, NSEvent.ModifierFlags)] = [space] + Array(repeating: right, count: 8) + Array(repeating: down, count: 5)
        // From the window's red button to its right edge: something to tell the pixels by at both corners.
        save(keyed(L.hintCopy, at: CGPoint(x: 198, y: 486), made + [one]), "51-buyutec-sag-kenar")
        save(keyed(L.hintCopy, at: CGPoint(x: 198, y: 486), made + [back, space]), "52-buyutec-oteki-kose")
        for (name, corner, end) in [("53-buyutec-sag-alt", CGPoint(x: 700, y: 300), CGPoint(x: 1100, y: 0)), ("54-buyutec-sol-ust", CGPoint(x: 400, y: 400), CGPoint(x: 0, y: 700)),
                                    ("55-buyutec-sag-ust", CGPoint(x: 700, y: 300), CGPoint(x: 1097, y: 697)), ("56-buyutec-sol-alt", CGPoint(x: 400, y: 400), CGPoint(x: 2.5, y: 2))] {
            let view = SelectionView(size: size, scale: 2, frozen: frozen, hint: L.hintCopy)
            view.showSelection(Geometry.rect(from: corner, to: end), to: end)
            save(view, name)
        }
        let plain = Self.desktop(size: size, scale: 1), low = SelectionView(size: size, scale: 1, frozen: Self.frozen(plain), hint: L.hintCopy)
        low.showSelection(CGRect(x: 204, y: 340, width: 160, height: 90))
        try? Self.drawn(low, scale: 1)?.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("57-buyutec-duz-ekran.png"))
        let off = SelectionView(size: size, scale: 2, frozen: frozen, hint: L.hintCopy, magnifies: false)
        off.showSelection(CGRect(x: 180, y: 220, width: 420, height: 260))
        save(off, "58-buyutec-kapali")
        save(keyed(L.hintCopy, magnifies: false, at: CGPoint(x: 180, y: 480), made + [one]), "59-buyutec-kapali-tusla")
        let window = SelectionView(size: size, scale: 2, frozen: frozen, hint: L.hintWindow), sky = CGRect(x: 680, y: 260, width: 320, height: 260)
        window.highlight(sky, label: L.takes(Words.pick("Garden: Weather", "Bahçe: Hava")), at: CGPoint(x: sky.minX, y: sky.maxY))
        save(window, "44-pencere-tusla")

        // Previews.
        let part = Bitmap.crop(desktop, to: CGRect(x: 360, y: 440, width: 840, height: 520))!
        let file = URL(fileURLWithPath: "/tmp/Kesit.png")
        func preview(_ image: CGImage, _ title: String, _ detail: String) -> PreviewView {
            PreviewView(content: .init(picture: PNG.thumbnail(image, side: 416), title: title, detail: detail, file: file))
        }
        save(PreviewView(content: .init(picture: PNG.thumbnail(part, side: 416), title: L.savedAndCopied, detail: L.previewDraw, file: file), hasTextButton: true),
             "04-onizleme-kopyalandi", backdrop: .systemTeal)
        func words(_ text: String?, _ title: String, _ detail: String) -> PreviewView { PreviewView(content: .init(text: text, title: title, detail: detail)) }
        save(words(Words.pick("Garden plan, spring\nTomatoes, 12 plants\nSow by 14 March\nThis line is longer than the others and goes on in a second one\nBasil, 6 pots\nRaised bed, south side\nLast line",
                              "Bahçe planı, ilkbahar\nDomates, 12 fide\nEkim: 14 Mart'a kadar\nBu satır ötekilerden uzun olduğu için ikinci satıra geçiyor\nFesleğen, 6 saksı\nIğdır, İstanbul\nSon satır"),
                   L.textCopied(lines: 12, links: 0), L.pasteText), "20-yazi", backdrop: .systemTeal)
        save(words("https://example.com/menu?table=12", L.textCopied(lines: 0, links: 1), L.openLink), "21-yazi-baglanti", backdrop: .systemTeal)
        save(words(nil, L.noText, L.noTextDetail), "22-yazi-yok", backdrop: .systemTeal)
        save(words(nil, L.readingText, L.readingTextDetail), "23-yazi-okunuyor", backdrop: .systemTeal)
        save(preview(Bitmap.crop(desktop, to: CGRect(x: 0, y: 0, width: 2200, height: 90))!, L.savedAndCopied, L.previewDraw), "05-onizleme-genis", backdrop: .systemTeal)
        save(preview(Bitmap.crop(desktop, to: CGRect(x: 360, y: 440, width: 60, height: 40))!, L.saved, L.previewDraw), "06-onizleme-kucuk", backdrop: .systemTeal)
        save(preview(Bitmap.crop(desktop, to: CGRect(x: 300, y: 0, width: 200, height: 1400))!, L.videoSaved, L.previewOpen), "07-onizleme-uzun", backdrop: .systemTeal)

        save(PreviewView(content: .init(picture: PNG.thumbnail(part, side: 416), title: L.videoSaved, detail: L.previewOpen, note: L.videoSilent, file: file)), "25-onizleme-sessiz-video", backdrop: .systemTeal)

        save(NoticeView(title: L.hiddenTitle, detail: L.hiddenDetail) {}, "16-simge-gizli", backdrop: .systemTeal)
        save(NoticeView(title: L.recordingTitle, detail: L.recordingDetail("⌥⌘0")) {}, "17-kayit-suruyor", backdrop: .systemTeal)
        let small = PNG.thumbnail(part, side: 416)
        save(PreviewView(content: .init(picture: small, title: L.waits, detail: L.previewDraw, note: L.waitsNote, file: file), hasTextButton: true), "28-bekliyor", backdrop: .systemTeal)
        save(PreviewView(content: .init(picture: small, title: L.copiedAndWaits, detail: L.previewDraw, file: file), hasTextButton: true), "29-kopyalandi-bekliyor", backdrop: .systemTeal)
        save(PreviewView(content: .init(picture: small, title: L.recordingCutShort, detail: L.previewOpen, note: L.stoppedForRoom, file: file)), "30-disk-doluyor", backdrop: .systemTeal)
        save(NoticeView(title: L.filmCutShort, detail: L.stoppedForRoom) {}, "31-tanitim-disk", backdrop: .systemTeal)
        save(NoticeView(title: L.recordingLost, detail: L.recordingLostDetail("Kesit 2026-05-14 09.41.00.mp4")) {}, "26-yarim-video", backdrop: .systemTeal)
        save(NoticeView(title: L.filmFound, detail: L.filmFoundDetail("\(L.filmFile) 2026-05-14 09.41.00.kesitfilm")) {}, "27-yarim-tanitim", backdrop: .systemTeal)

        // Drawing, in place and shrunk.
        let editor = EditorView(size: size, image: part, scale: 2, origin: CGPoint(x: 180, y: 220))
        editor.addToolbar()
        editor.canvas.add([
            .box(CGRect(x: 40, y: 50, width: 300, height: 90)),
            .arrow(from: CGPoint(x: 470, y: 388), to: CGPoint(x: 584, y: 232)),
            .text(Words.pick("Move this one", "Bunu taşı"), at: CGPoint(x: 330, y: 392)),
            .highlight(CGRect(x: 40, y: 230, width: 420, height: 44)),
            .blur(CGRect(x: 40, y: 300, width: 420, height: 50), seed: 7),
            .pen((0..<40).map { CGPoint(x: 560 + CGFloat($0) * 6, y: 90 + sin(CGFloat($0) / 4) * 26) }),
        ])
        save(editor, "08-cizim", backdrop: NSColor(patternImage: NSImage(cgImage: desktop, size: size)))
        let full = EditorView(size: size, image: desktop, scale: 2, origin: nil)
        full.addToolbar()
        full.canvas.tool = .blur
        save(full, "09-cizim-tam-ekran", backdrop: NSColor(patternImage: NSImage(cgImage: desktop, size: size)))
        save(ToolbarView(), "10-cubuk", backdrop: .systemTeal)
        // Worked with the keys: a ring around the button that has them, here beside a chosen tool on a Mac whose color is yellow.
        let keyed = ToolbarView()
        BarButton.accent = .systemYellow
        keyed.show(tool: .pen, canUndo: true)
        BarButton.accent = .controlAccentColor
        _ = keyed.stops[3].becomeFirstResponder()
        save(keyed, "36-cubuk-klavye", backdrop: .systemTeal)
        let chosen = ToolbarView()
        chosen.show(tool: .pen, canUndo: false)
        _ = chosen.stops[2].becomeFirstResponder()
        save(chosen, "37-cubuk-klavye-secili", backdrop: .systemTeal)

        // Marks put there with the keys, each with the line that says what they do next.
        for (name, tool, origin) in [("45-cizim-tusla-kutu", Tool.box, CGPoint(x: 180, y: 220)), ("46-cizim-tusla-ok", .arrow, CGPoint(x: 180, y: 220)), ("47-cizim-tusla-bulanik", .blur, CGPoint(x: 180, y: 10)),
                                     ("48-cizim-tusla-vurgu", .highlight, CGPoint(x: 180, y: 220))] {
            let held = EditorView(size: size, image: part, scale: 2, origin: origin)
            held.addToolbar()
            held.canvas.tool = tool
            held.canvas.place()
            save(held, name, backdrop: NSColor(patternImage: NSImage(cgImage: desktop, size: size)))
        }
        for (name, tool) in [("49-cizim-tusla-once", Tool.highlight), ("50-cizim-tusla-kalem", .pen)] {
            let next = EditorView(size: size, image: part, scale: 2, origin: CGPoint(x: 180, y: 220))
            next.addToolbar()
            next.canvas.tool = tool
            next.canvas.guides = true
            save(next, name, backdrop: NSColor(patternImage: NSImage(cgImage: desktop, size: size)))
        }

        // A long text begun near the right edge, and what the drawing says when the disk is full.
        let written = EditorView(size: size, image: part, scale: 2, origin: CGPoint(x: 180, y: 220))
        written.addToolbar()
        written.canvas.add([.text(Words.pick("This number is wrong, it has to match the list\nSecond line", "Bu sayı yanlış, listedekiyle aynı olmalı\nİkinci satır"), at: CGPoint(x: 480, y: 60)),
                                     .text(Words.pick("Top edge", "Üst kenar"), at: CGPoint(x: 40, y: 0))])
        written.tell(L.drawingNotWritten, L.drawingNotWrittenDetail)
        save(written, "24-cizim-yazilamadi", backdrop: NSColor(patternImage: NSImage(cgImage: desktop, size: size)))

        // Settings.
        for dark in [false, true] {
            let settings = SettingsView()
            settings.setFrameSize(settings.fittingSize)
            save(settings, dark ? "12-ayarlar-koyu" : "11-ayarlar", dark: dark, backdrop: .windowBackgroundColor)
        }
        // Every shortcut taken, and no permission for the microphone: Settings at its fullest.
        for action in Action.allCases { HotKeys.shared.clashes[action] = action == .window ? .system : .otherApp }
        for dark in [false, true] {
            let settings = SettingsView()
            settings.setFrameSize(settings.fittingSize)
            save(settings, dark ? "38-ayarlar-cakisma-koyu" : "32-ayarlar-cakisma", dark: dark, backdrop: .windowBackgroundColor)
        }
        HotKeys.shared.clashes = [:]
        // The welcome: new, asked, allowed, and with keys another app has.
        for (name, isAllowed, wasAsked, dark) in [("33-karsilama", false, false, false), ("34-karsilama-soruldu", false, true, false), ("35-karsilama-izinli", true, true, true),
                                                    ("39-karsilama-izinli-acik", true, true, false)] {
            HotKeys.shared.clashes = wasAsked && !isAllowed ? [.areaCopy: .otherApp, .window: .system] : [:]
            let welcome = WelcomeView()
            welcome.show(isAllowed: isAllowed, wasAsked: wasAsked)
            welcome.setFrameSize(welcome.fittingSize)
            save(welcome, name, dark: dark, backdrop: .windowBackgroundColor)
        }
        HotKeys.shared.clashes = [:]
        let field = ShortcutField(action: .areaCopy) {}, clash = NSStackView(views: [field, field.note])
        clash.orientation = .vertical
        clash.alignment = .leading
        field.show(.otherApp)
        clash.setFrameSize(clash.fittingSize)
        save(clash, "13-kisayol-cakisma", backdrop: .windowBackgroundColor)

        // The menu's row of last captures, one of them a video.
        let store = RecentCaptures(folder: folder.appendingPathComponent("serit", isDirectory: true))
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        let parts = [CGRect(x: 360, y: 440, width: 840, height: 520), CGRect(x: 0, y: 0, width: 2200, height: 90), CGRect(x: 1360, y: 360, width: 640, height: 520),
                     CGRect(x: 0, y: 0, width: 2200, height: 1400), CGRect(x: 300, y: 0, width: 200, height: 1400)]
        let captures = parts.enumerated().compactMap { index, rect -> Capture? in
            let capture = Capture(kind: index == 2 ? .video : .image, cached: file)
            guard let part = Bitmap.crop(desktop, to: rect), let small = PNG.thumbnail(part, side: Thumbnails.side) else { return nil }
            return PNG.write(small, scale: 1, to: store.smallPicture(of: capture)) ? capture : nil
        }
        for dark in [false, true] {
            save(RecentsView(captures: captures, store: store) { _ in }, dark ? "19-son-cekimler-koyu" : "18-son-cekimler", dark: dark, backdrop: .windowBackgroundColor)
        }

        // The menu bar icon.
        for dark in [false, true] {
            let row = NSStackView()
            row.spacing = 18
            row.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
            for icon in [StatusMenu.icon(), StatusMenu.recordingIcon()] {
                let view = NSImageView(image: icon ?? NSImage())
                view.contentTintColor = .labelColor
                row.addArrangedSubview(view)
            }
            let clock = NSTextField(labelWithAttributedString: StatusMenu.time(754))
            row.setCustomSpacing(2, after: row.arrangedSubviews[1])
            row.addArrangedSubview(clock)
            row.setFrameSize(row.fittingSize)
            save(row, dark ? "15-simge-koyu" : "14-simge", dark: dark, backdrop: .windowBackgroundColor)
        }
    }

    private static func save(_ view: NSView, to file: URL, dark: Bool, backdrop: NSColor?) {
        try? drawn(view, dark: dark, backdrop: backdrop)?.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// A view as it would look, without showing it.
    static func drawn(_ view: NSView, scale: CGFloat = 2, dark: Bool = false, backdrop: NSColor? = nil) -> NSBitmapImageRep? {
        // Before they belong to a window: layers can only be in one place.
        selections = [:]
        takeSelections(in: view, scale: scale)
        defer { selections = [:] }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: view.frame.size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()), pixelsHigh: Int((size.height * scale).rounded()), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            if let backdrop {
                backdrop.setFill()
                CGRect(origin: .zero, size: size).fill()
            }
            render(view, in: context)
        }
        NSGraphicsContext.restoreGraphicsState()
        window.contentView = nil
        return rep
    }

    /// The frozen screen's surface and the magnifier are the graphics processor's work, and so are their pictures.
    private static var selections: [ObjectIdentifier: CGImage] = [:]

    private static func takeSelections(in view: NSView, scale: CGFloat) {
        if let selection = view as? SelectionView, let layer = selection.layer { selections[ObjectIdentifier(selection)] = LayerPicture.take(layer, scale: scale) }
        view.subviews.forEach { takeSelections(in: $0, scale: scale) }
    }

    /// A window that is never shown has no finished layer tree, so each view is drawn in turn: its layer's own colors and
    /// picture, what it draws, then its subviews.
    private static func render(_ view: NSView, in context: NSGraphicsContext) {
        guard !view.isHidden else { return }
        let cg = context.cgContext
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setAlpha(view.alphaValue)
        if let picture = selections[ObjectIdentifier(view)] { return cg.draw(picture, in: view.bounds) }
        if view is NSControl || view is NSBox || !(view.wantsLayer || !view.subviews.isEmpty) {
            if let color = view.layer?.backgroundColor {
                cg.addPath(CGPath(roundedRect: view.bounds, cornerWidth: view.layer?.cornerRadius ?? 0, cornerHeight: view.layer?.cornerRadius ?? 0, transform: nil))
                cg.setFillColor(color)
                cg.fillPath()
            }
            view.displayIgnoringOpacity(view.bounds, in: context)
            return
        }
        if let layer = view.layer {
            let shape = CGPath(roundedRect: view.bounds, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius, transform: nil)
            if let color = layer.backgroundColor {
                cg.addPath(shape)
                cg.setFillColor(color)
                cg.fillPath()
            }
            if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                let image = contents as! CGImage
                cg.saveGState()
                cg.addPath(shape)
                cg.clip()
                let own = CGSize(width: image.width, height: image.height)
                let factor = layer.contentsGravity == .center ? 1 : min(view.bounds.width / own.width, view.bounds.height / own.height)
                let place = CGSize(width: own.width * factor, height: own.height * factor)
                cg.draw(image, in: CGRect(x: view.bounds.midX - place.width / 2, y: view.bounds.midY - place.height / 2, width: place.width, height: place.height))
                cg.restoreGState()
            }
            if view is CanvasView {
                // Top-left coordinates, as AppKit gives a flipped view.
                cg.saveGState()
                cg.translateBy(x: 0, y: view.bounds.height)
                cg.scaleBy(x: 1, y: -1)
                view.draw(view.bounds)
                cg.restoreGState()
            }
            if layer.borderWidth > 0, let color = layer.borderColor {
                cg.addPath(shape)
                cg.setStrokeColor(color)
                cg.setLineWidth(layer.borderWidth)
                cg.strokePath()
            }
        }
        for child in view.subviews {
            cg.saveGState()
            cg.translateBy(x: child.frame.minX, y: child.frame.minY)
            render(child, in: context)
            cg.restoreGState()
        }
    }

    /// The made-up desktop as a captured screen.
    static func frozen(_ image: CGImage) -> FrozenScreen {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: FrozenScreen.space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        return FrozenScreen(buffer: buffer!)
    }

    /// A desktop that looks like one: hills, a menu bar, a window with a list, one with the weather, and a dock. Nothing in
    /// it is anyone's. `clock`: Kesit records, for so many seconds.
    static func desktop(size: CGSize, scale: CGFloat, clock: Double? = nil) -> CGImage {
        let context = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.scaleBy(x: scale, y: scale)
        func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
        func blend(_ from: NSColor, _ to: NSColor, in path: NSBezierPath, angle: CGFloat = -90) { NSGradient(starting: from, ending: to)?.draw(in: path, angle: angle) }
        func write(_ text: String, _ x: CGFloat, _ y: CGFloat, _ points: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = NSColor(white: 0.13, alpha: 1)) {
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: points, weight: weight), .foregroundColor: color])
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        // The sky, the sun and three rows of hills.
        blend(color(0.38, 0.62, 0.90), color(0.99, 0.82, 0.66), in: NSBezierPath(rect: CGRect(origin: .zero, size: size)))
        color(1, 0.95, 0.82, 0.9).setFill()
        NSBezierPath(ovalIn: CGRect(x: size.width * 0.80, y: size.height * 0.52, width: 74, height: 74)).fill()
        for (index, hill) in [(0.46, 52.0, 0.0), (0.33, 44.0, 1.9), (0.19, 36.0, 4.1)].enumerated() {
            let path = NSBezierPath()
            path.move(to: .zero)
            for step in 0...110 {
                let x = size.width * CGFloat(step) / 110, wave = sin(Double(step) / 17 + hill.2) + 0.45 * sin(Double(step) / 7 + hill.2 * 2)
                path.line(to: CGPoint(x: x, y: size.height * hill.0 + hill.1 * wave))
            }
            path.line(to: CGPoint(x: size.width, y: 0))
            path.close()
            let tones: [(NSColor, NSColor)] = [(color(0.52, 0.66, 0.72), color(0.42, 0.58, 0.60)), (color(0.36, 0.56, 0.50), color(0.26, 0.46, 0.40)), (color(0.20, 0.41, 0.34), color(0.10, 0.26, 0.23))]
            blend(tones[index].0, tones[index].1, in: path)
        }
        // The menu bar, with Kesit's icon in it.
        NSColor(white: 1, alpha: 0.72).setFill()
        CGRect(x: 0, y: size.height - 24, width: size.width, height: 24).fill()
        var left: CGFloat = 18
        for (index, name) in [Words.pick("Garden", "Bahçe"), Words.pick("File", "Dosya"), Words.pick("Edit", "Düzen"), Words.pick("View", "Görüntü")].enumerated() {
            write(name, left, size.height - 20, 13, index == 0 ? .bold : .regular)
            left += (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: index == 0 ? .bold : .regular)]).width + 18
        }
        write(Words.pick("Thu 14 May  9:41", "14 May Per  9:41"), size.width - 122, size.height - 20, 13, .medium)
        if let clock {
            let time = StatusMenu.time(clock), left = size.width - 142 - time.size().width
            StatusMenu.recordingIcon()?.draw(in: CGRect(x: left - 18, y: size.height - 21, width: 18, height: 18))
            time.draw(at: CGPoint(x: left, y: size.height - 20))
        } else if let icon = StatusMenu.icon() { icon.draw(in: CGRect(x: size.width - 154, y: size.height - 21, width: 18, height: 18), from: .zero, operation: .sourceOver, fraction: 0.85) }

        func window(_ rect: CGRect, title: String, light: Bool, fill: () -> Void) {
            let shape = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            (shadow.shadowColor, shadow.shadowBlurRadius, shadow.shadowOffset) = (NSColor(white: 0, alpha: 0.35), 26, CGSize(width: 0, height: -10))
            shadow.set()
            NSColor.white.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            fill()
            for (index, dot) in [color(1, 0.37, 0.34), color(1, 0.74, 0.18), color(0.16, 0.79, 0.25)].enumerated() {
                dot.setFill()
                NSBezierPath(ovalIn: CGRect(x: rect.minX + 13 + CGFloat(index) * 19, y: rect.maxY - 21, width: 12, height: 12)).fill()
            }
            write(title, rect.minX + 78, rect.maxY - 23, 13, .semibold, light ? NSColor(white: 0.30, alpha: 1) : NSColor(white: 1, alpha: 0.9))
            NSGraphicsContext.restoreGraphicsState()
        }
        let plan = CGRect(x: 180, y: 160, width: 420, height: 340)
        window(plan, title: Words.pick("Garden", "Bahçe"), light: true) {
            color(0.985, 0.985, 0.975).setFill()
            plan.fill()
            color(0.94, 0.945, 0.93).setFill()
            CGRect(x: plan.minX, y: plan.maxY - 30, width: plan.width, height: 30).fill()
            write(Words.pick("Garden plan", "Bahçe planı"), plan.minX + 24, plan.maxY - 68, 21, .bold)
            write(Words.pick("Spring, south side", "İlkbahar, güney yanı"), plan.minX + 24, plan.maxY - 88, 13, .regular, NSColor(white: 0.45, alpha: 1))
            let lines = [Words.pick("Tomatoes, 12 plants", "Domates, 12 fide"), Words.pick("Sow before 14 March", "14 Mart'tan önce ek"), Words.pick("Gate code 4815 2093", "Kapı kodu 4815 2093"),
                         Words.pick("Basil, 6 pots", "Fesleğen, 6 saksı"), Words.pick("Water in the evening", "Akşam sula")]
            for (index, line) in lines.enumerated() {
                let y = plan.maxY - 116 - CGFloat(index) * 37, ring = NSBezierPath(ovalIn: CGRect(x: plan.minX + 24, y: y + 1, width: 15, height: 15))
                color(0.24, 0.60, 0.40).set()
                ring.lineWidth = 1.4
                if index == 0 { ring.fill() } else { ring.stroke() }
                write(line, plan.minX + 48, y, 15)
            }
            // The beds, seen from above.
            for (index, bed) in [CGRect(x: 296, y: 194, width: 104, height: 30), CGRect(x: 296, y: 154, width: 104, height: 30), CGRect(x: 296, y: 96, width: 48, height: 48), CGRect(x: 352, y: 96, width: 48, height: 48)].enumerated() {
                let bed = bed.offsetBy(dx: plan.minX, dy: plan.minY)
                color(0.80, 0.89, 0.76).setFill()
                NSBezierPath(roundedRect: bed, xRadius: 6, yRadius: 6).fill()
                [color(0.86, 0.33, 0.27), color(0.24, 0.60, 0.40), color(0.93, 0.70, 0.25), color(0.49, 0.42, 0.80)][index].setFill()
                // Plants 14 points apart, the same room around them on every side.
                let across = Int((bed.width - 8) / 14), up = Int((bed.height - 2) / 14)
                for x in 0..<across { for y in 0..<up {
                    NSBezierPath(ovalIn: CGRect(x: bed.midX + (CGFloat(x) - CGFloat(across - 1) / 2) * 14 - 3.5, y: bed.midY + (CGFloat(y) - CGFloat(up - 1) / 2) * 14 - 3.5, width: 7, height: 7)).fill()
                } }
            }
        }
        let sky = CGRect(x: 680, y: 260, width: 320, height: 260)
        window(sky, title: Words.pick("Weather", "Hava"), light: false) {
            blend(color(0.20, 0.42, 0.78), color(0.42, 0.66, 0.92), in: NSBezierPath(rect: sky))
            write("21°", sky.minX + 24, sky.maxY - 118, 56, .thin, .white)
            write(Words.pick("Sunny, light wind", "Güneşli, hafif rüzgâr"), sky.minX + 27, sky.maxY - 138, 14, .medium, .white)
            color(1, 0.86, 0.35).setFill()
            NSBezierPath(ovalIn: CGRect(x: sky.maxX - 92, y: sky.maxY - 108, width: 56, height: 56)).fill()
            let days = Words.isTurkish ? ["Cum", "Cmt", "Paz", "Pzt", "Sal"] : ["Fri", "Sat", "Sun", "Mon", "Tue"]
            for (index, day) in days.enumerated() {
                let x = sky.minX + 26 + CGFloat(index) * 56, warm = [22, 24, 23, 19, 20][index]
                write(day, x, sky.minY + 70, 12, .medium, NSColor(white: 1, alpha: 0.85))
                NSColor(white: 1, alpha: 0.85).setFill()
                NSBezierPath(roundedRect: CGRect(x: x + 9, y: sky.minY + 36, width: 6, height: CGFloat(warm - 12) * 2.4), xRadius: 3, yRadius: 3).fill()
                write("\(warm)°", x + 1, sky.minY + 14, 12, .regular, .white)
            }
        }
        // The dock.
        let dock = CGRect(x: size.width / 2 - 186, y: 12, width: 372, height: 58)
        NSColor(white: 1, alpha: 0.38).setFill()
        NSBezierPath(roundedRect: dock, xRadius: 17, yRadius: 17).fill()
        for (index, tone) in [color(0.24, 0.60, 0.40), color(0.20, 0.45, 0.85), color(0.93, 0.70, 0.25), color(0.86, 0.33, 0.27), color(0.49, 0.42, 0.80), color(0.30, 0.68, 0.72), color(0.55, 0.57, 0.60)].enumerated() {
            let tile = NSBezierPath(roundedRect: CGRect(x: dock.minX + 11 + CGFloat(index) * 51, y: dock.minY + 8, width: 42, height: 42), xRadius: 10, yRadius: 10)
            blend(tone.blended(withFraction: 0.25, of: .white) ?? tone, tone, in: tile)
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }
}
