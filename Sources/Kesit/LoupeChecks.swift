import AppKit
import Carbon.HIToolbox
import KesitCore

/// A part of the headless check: whether the magnifier shows the very pixels where the area will end. The screen is made up, and
/// every pixel of it tells by its color where it is; the magnifier's picture comes from the graphics processor, as on a real
/// screen (LayerPicture.swift).
extension AccessChecks {
    /// As HeadlessCheck.madeUpScreen paints it.
    private static func color(_ x: Int, _ y: Int) -> [Int] { [(x + y) % 239, y % 241, x % 251] }

    /// Red, green and blue of a picture's pixels, from the top left.
    struct Pixels {
        let data: CFData, rowBytes: Int, width: Int, height: Int

        init?(_ image: CGImage?) {
            guard let image, image.bitsPerPixel == 32, let data = image.dataProvider?.data else { return nil }
            (self.data, rowBytes, width, height) = (data, image.bytesPerRow, image.width, image.height)
        }

        /// The pictures here lie in memory as blue, green, red.
        func at(_ x: Int, _ y: Int) -> [Int] {
            guard x >= 0, y >= 0, x < width, y < height, let bytes = CFDataGetBytePtr(data) else { return [] }
            return (0..<3).map { Int(bytes[y * rowBytes + x * 4 + 2 - $0]) }
        }
    }

    /// Compares every square of the magnifier with the pixel it stands for: as it is inside the area, darker outside of it, and
    /// dark where there is no screen. Says what is wrong.
    ///
    /// `picture` is the whole view as it looks, `color` what the screen has at a pixel.
    static func wrongSquares(_ view: SelectionView, _ scale: CGFloat, area: CGRect?, screen: (width: Int, height: Int), picture: Pixels?, color: (Int, Int) -> [Int]) -> [String] {
        guard let shown = view.loupe.view, let picture else { return ["büyüteç yok"] }
        let glass = view.loupe.glassFrame, half = LoupeView.cells / 2
        var wrong: [String] = []
        for row in 0..<LoupeView.cells {
            for column in 0..<LoupeView.cells {
                let x = shown.x - half + column, y = shown.y - half + row
                // The middle of the square, clear of the lines.
                let place = CGPoint(x: glass.minX + (CGFloat(column) + 0.5) * Loupe.cell, y: glass.maxY - (CGFloat(row) + 0.5) * Loupe.cell)
                let seen = picture.at(Int(place.x * scale), Int((view.bounds.height - place.y) * scale))
                let isScreen = x >= 0 && y >= 0 && x < screen.width && y < screen.height, isInside = area.map { $0.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) } ?? true
                let expected = isScreen ? color(x, y).map { isInside ? $0 : Int((Double($0) * 0.4).rounded()) } : [5, 5, 5]
                if seen.count != 3 || zip(seen, expected).contains(where: { abs($0 - $1) > 5 }) { wrong.append("\(x),\(y): \(seen) yerine \(expected)") }
            }
        }
        return wrong
    }

    static func magnifier() {
        let size = CGSize(width: 420, height: 300)
        for scale in [1.0, 2.0] as [CGFloat] {
            let screen = (width: Int(size.width * scale), height: Int(size.height * scale)), name = "\(Int(scale))x"
            guard let frozen = HeadlessCheck.madeUpScreen(width: screen.width, height: screen.height) else { return check(false, "yapay ekran yok") }
            let view = SelectionView(size: size, scale: scale, frozen: frozen, hint: L.hintCopy)
            var chosen: [CGRect] = []
            view.onSelect = { chosen.append($0) }
            func press(_ code: Int, _ flags: NSEvent.ModifierFlags = [], times: Int = 1) { for _ in 0..<times { AccessChecks.press(code, "", flags) { view } } }
            func mouse(_ type: NSEvent.EventType, _ at: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
                guard let event = NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                switch type {
                case .mouseMoved: view.mouseMoved(with: event)
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
            func pixels(_ rect: CGRect) -> CGRect { Geometry.pixelRect(rect, viewSize: size, imageWidth: screen.width, imageHeight: screen.height) }
            func wrong(_ area: CGRect? = nil) -> [String] {
                wrongSquares(view, scale, area: area, screen: screen, picture: view.layer.flatMap { Pixels(LayerPicture.take($0, scale: scale)) }, color: color)
            }
            func say(_ list: [String]) -> String { list.isEmpty ? "" : " (\(list.count) yanlış, ilki \(list[0]))" }

            // The pointer over the screen, in its corners and past its edge.
            var misses: [String] = []
            for at in [CGPoint(x: 211, y: 140), CGPoint(x: 100.5, y: 77.5), CGPoint(x: 2, y: 297), CGPoint(x: 420, y: 0), CGPoint(x: 0, y: 300), CGPoint(x: 417, y: 4)] {
                view.pointerMoved(to: at, inside: true)
                misses += wrong()
            }
            check(misses.isEmpty, "\(name): büyüteç imlecin altındaki 16 × 16 pikseli birebir gösteriyor, ekranın dışını karanlık\(say(misses))")
            view.pointerMoved(to: CGPoint(x: 211, y: 140), inside: true)
            check(view.loupe.words == [L.place(Int(211 * scale), Int(160 * scale))] && view.words == L.hintCopy, "\(name): altında yeri yazıyor (\(view.loupe.words))")

            // Drags to all four corners: what the magnifier shows as the last pixel is the last one of the picture.
            misses = []
            var lasts: [String] = []
            for (from, to) in [(CGPoint(x: 120, y: 220), CGPoint(x: 260.5, y: 101)), (CGPoint(x: 260, y: 101), CGPoint(x: 120.5, y: 220)), (CGPoint(x: 120, y: 101), CGPoint(x: 263, y: 219.5)), (CGPoint(x: 300, y: 250), CGPoint(x: 77.5, y: 33.5))] {
                chosen = []
                mouse(.mouseMoved, from)
                mouse(.leftMouseDown, from)
                mouse(.leftMouseDragged, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
                mouse(.leftMouseDragged, to)
                guard let hole = view.hole, let shown = view.loupe.view else { lasts.append("alan yok"); continue }
                let area = pixels(hole)
                misses += wrong(area)
                if view.loupe.words.last != L.pixels(Int(area.width), Int(area.height)) { lasts.append("ölçü \(view.loupe.words)") }
                mouse(.leftMouseUp, to)
                guard let rect = chosen.first, let picture = Pixels(frozen.crop(pixels(rect))) else { lasts.append("resim yok"); continue }
                // The corner under the pointer, as the magnifier has it.
                let x = to.x > from.x ? shown.x - 1 : shown.x, y = to.y < from.y ? shown.y - 1 : shown.y
                let seen = picture.at(to.x > from.x ? picture.width - 1 : 0, to.y < from.y ? picture.height - 1 : 0)
                if seen != color(x, y) { lasts.append("\(seen) yerine \(color(x, y))") }
                // And the corner where it began.
                let start = LoupeView(at: Geometry.snapped(from, in: size, scale: scale), viewSize: size, imageWidth: screen.width, imageHeight: screen.height)
                let first = picture.at(to.x > from.x ? 0 : picture.width - 1, to.y < from.y ? 0 : picture.height - 1)
                if first != color(to.x > from.x ? start.x : start.x - 1, to.y < from.y ? start.y : start.y - 1) { lasts.append("baştaki köşe \(first)") }
                view.pointerMoved(to: .zero, inside: false)
            }
            check(misses.isEmpty, "\(name): sürüklerken içerisi parlak, dışarısı karanlık, sınır tam pikselde\(say(misses))")
            check(lasts.isEmpty, "\(name): fareyle seçilen alan büyüteçte görülen pikselde başlıyor ve bitiyor\(say(lasts))")

            // With the keys, one pixel at a time, at both corners.
            chosen = []
            view.pointer = { CGPoint(x: 150, y: 200) }
            press(kVK_Space)
            press(kVK_RightArrow, .option)
            press(kVK_DownArrow, .shift, times: 7)
            press(kVK_RightArrow)
            let right = (view.loupe.words, view.hole.map(pixels) ?? .zero, wrong(view.hole.map(pixels)))
            check(right.0.count == 3 && right.0[2] == L.edge(.right) && right.1.width == 101 && right.2.isEmpty && view.words == L.adjust, "\(name): ok tuşu sağ kenarı 1 piksel oynatıyor, adı ve çizgisi büyüteçte\(say(right.2))")
            press(kVK_Space)
            press(kVK_UpArrow)
            check(view.loupe.words.last == L.edge(.top) && view.hole.map(pixels)?.height == 71 && wrong(view.hole.map(pixels)).isEmpty, "\(name): boşluktan sonra üst kenar 1 piksel oynuyor")
            let expected = view.hole.map(pixels) ?? .zero
            press(kVK_Return)
            let cut = Pixels(chosen.first.flatMap { frozen.crop(pixels($0)) })
            check(cut?.width == 101 && cut?.height == 71 && cut?.at(0, 0) == color(Int(expected.minX), Int(expected.minY)) && cut?.at(100, 70) == color(Int(expected.maxX) - 1, Int(expected.maxY) - 1),
                  "\(name): tuşlarla seçilen alan tam o piksellerde bitiyor (\(cut?.width ?? 0) × \(cut?.height ?? 0))")

            // Let go with ⇧: it waits for the keys, and the pointer leaves it alone.
            view.dropAim()
            chosen = []
            heard = []
            mouse(.leftMouseDown, CGPoint(x: 100, y: 200))
            mouse(.leftMouseDragged, CGPoint(x: 200, y: 120), .shift)
            check(view.words == L.releaseToAdjust, "\(name): sürüklerken ince ayarın nasıl yapılacağı yazıyor")
            mouse(.leftMouseUp, CGPoint(x: 200, y: 120), .shift)
            check(chosen.isEmpty && view.staysOpen && view.hole == CGRect(x: 100, y: 120, width: 100, height: 80) && heard.last?.hasSuffix(L.staysOpen) == true, "\(name): ⇧ ile bırakınca alan açık kalıyor, söyleniyor")
            mouse(.mouseMoved, CGPoint(x: 320, y: 40))
            press(kVK_LeftArrow, times: 3)
            press(kVK_DownArrow)
            let adjusted = CGRect(x: 100, y: 120 - 1 / scale, width: 100 - 3 / scale, height: 80 + 1 / scale)
            check(view.hole == adjusted && view.loupe.words.last == L.edge(.bottom), "\(name): fare oynasa da alan yerinde, oklar kenarlarını ayarlıyor (\(view.hole ?? .zero))")
            mouse(.leftMouseDown, CGPoint(x: 320, y: 40))
            mouse(.leftMouseUp, CGPoint(x: 320, y: 40))
            check(chosen == [adjusted], "\(name): tıklamak ayarlanmış alanı alıyor")
            view.dropAim()
            chosen = []
            mouse(.leftMouseDown, CGPoint(x: 100, y: 200))
            mouse(.leftMouseDragged, CGPoint(x: 200, y: 120))
            mouse(.leftMouseUp, CGPoint(x: 200, y: 120))
            check(chosen == [CGRect(x: 100, y: 120, width: 100, height: 80)] && !view.staysOpen, "\(name): ⇧ olmadan bırakmak eskisi gibi hemen alıyor")

            // A hand that slips while it clicks, and a new drag that comes to nothing.
            func leaveOpen() {
                view.dropAim()
                chosen = []
                mouse(.leftMouseDown, CGPoint(x: 100, y: 200))
                mouse(.leftMouseDragged, CGPoint(x: 200, y: 120))
                mouse(.leftMouseUp, CGPoint(x: 200, y: 120), .shift)
                press(kVK_RightArrow)
            }
            let kept = CGRect(x: 100, y: 120, width: 100 + 1 / scale, height: 80)
            leaveOpen()
            mouse(.leftMouseDown, CGPoint(x: 300, y: 60))
            mouse(.leftMouseDragged, CGPoint(x: 307, y: 55))
            mouse(.leftMouseUp, CGPoint(x: 307, y: 55))
            check(chosen == [kept], "\(name): tıklarken el kaysa da ayarlanmış alan alınıyor")
            leaveOpen()
            mouse(.leftMouseDown, CGPoint(x: 300, y: 60))
            mouse(.leftMouseDragged, CGPoint(x: 340, y: 61))
            mouse(.leftMouseUp, CGPoint(x: 340, y: 61))
            check(chosen.isEmpty && view.staysOpen && view.hole == kept, "\(name): boşa çıkan yeni sürükleme ayarlanmış alanı geri getiriyor")

            // While there is no height yet: the size is there, the edge has its name, and all of it stands on the plate.
            view.dropAim()
            press(kVK_RightArrow)
            press(kVK_Space)
            check(view.loupe.words.count == 1 && view.loupe.wordsAreInside, "\(name): köşe yeni konmuşken oynayan kenar yok (\(view.loupe.words))")
            press(kVK_RightArrow, times: 3)
            check(view.loupe.words.dropFirst() == [L.pixels(3, 0), L.edge(.right)] && view.loupe.wordsAreInside, "\(name): yalnız yana büyürken ölçü ve kenarın adı yerinde (\(view.loupe.words))")
            mouse(.mouseMoved, CGPoint(x: 260, y: 120))
            check(view.loupe.words.count == 2 && view.accessibilityValue() as? String == (view.hole.map(pixels)).map { L.pixelsSpoken(Int($0.width), Int($0.height)) }, "\(name): iki kenarı birden fare oynatırken tek kenar söylenmiyor")

            // For a video, whose sides are even: the last pixel that is shown is one that is recorded.
            view.dropAim()
            chosen = []
            view.isEven = true
            mouse(.leftMouseDown, CGPoint(x: 100, y: 200))
            mouse(.leftMouseDragged, CGPoint(x: 201, y: 121))
            mouse(.leftMouseUp, CGPoint(x: 201, y: 121), .shift)
            press(kVK_RightArrow)
            press(kVK_UpArrow)
            let even = view.hole.map(pixels) ?? .zero, made = Geometry.videoArea(view.hole ?? .zero, scale: scale)
            check(Int(even.width) % 2 == 0 && Int(even.height) % 2 == 0 && made.width == Int(even.width) && made.height == Int(even.height) && wrong(even).isEmpty,
                  "\(name): videoda alan çift sayıda piksel, büyüteçte görülen son piksel de kaydediliyor (\(Int(even.width)) × \(Int(even.height)))")

            view.letGo()
            check(!view.isEven, "\(name): sonraki seçim yine tek pikselle")
            check(view.loupe.picture == nil && view.loupe.plate.isHidden && !view.staysOpen, "\(name): seçim bitince büyüteç görüntüyü bırakıyor")
            view.begin(frozen: frozen, hint: L.hintCopy, magnifies: false)
            view.onSelect = { chosen.append($0) }
            mouse(.leftMouseDown, CGPoint(x: 100, y: 200))
            mouse(.leftMouseDragged, CGPoint(x: 200, y: 120))
            check(view.loupe.plate.isHidden && view.loupe.picture == nil && view.words == L.pixels(Int(100 * scale), Int(80 * scale)), "\(name): kapalıyken büyüteç yok, ölçü imlecin yanında")
            mouse(.leftMouseUp, CGPoint(x: 200, y: 120), .shift)
            check(view.staysOpen && view.words == L.takes(L.pixels(Int(100 * scale), Int(80 * scale))), "\(name): kapalıyken de ⇧ alanı açık bırakıyor")
            view.letGo()
        }
        places()
        speed()
    }

    /// On every screen of this Mac, with every line of words: inside the screen, and never over the place or over each other.
    private static func places() {
        guard let picture = Snapshots.desktop(size: CGSize(width: 300, height: 200), scale: 1) as CGImage? else { return }
        var wrong: [String] = []
        for size in Set(NSScreen.screens.map(\.frame.size.width)).compactMap({ width in NSScreen.screens.first { $0.frame.width == width }?.frame.size }) + [CGSize(width: 1024, height: 640)] {
            for hint in [L.hintCopy, L.hintFilm] {
                let view = SelectionView(size: size, scale: 2, frozen: Snapshots.frozen(picture), hint: hint)
                func look(_ point: CGPoint, _ what: String) {
                    let plate = view.loupe.plate.frame, words = view.wordsFrame, around = CGRect(origin: point, size: .zero).insetBy(dx: -12, dy: -12)
                    if !view.bounds.contains(plate) || !view.bounds.contains(words) || plate.intersects(words) || plate.intersects(around) || words.intersects(around) || !view.loupe.wordsAreInside { wrong.append("\(what) \(point) (\(size))") }
                }
                for column in 0...12 {
                    for row in 0...12 {
                        let point = CGPoint(x: size.width * CGFloat(column) / 12, y: size.height * CGFloat(row) / 12)
                        view.pointerMoved(to: point, inside: true)
                        look(point, "imleç")
                        for corner in [CGPoint(x: size.width / 2, y: size.height / 2), .zero, CGPoint(x: size.width, y: size.height)] {
                            view.showSelection(Geometry.rect(from: corner, to: point), to: point)
                            look(point, "alan")
                        }
                    }
                }
                view.letGo()
            }
        }
        check(wrong.isEmpty, "büyüteç ve yazı hiçbir ekranda kesilen yeri örtmüyor, dışarı taşmıyor, üst üste gelmiyor\(wrong.isEmpty ? "" : " (\(wrong.count): \(wrong.prefix(2)))")")
    }

    /// What one step of the pointer costs this process. What the display does with it is measured on a real screen, by hand.
    private static func speed() {
        guard let frozen = HeadlessCheck.madeUpScreen(width: 3024, height: 1964) else { return }
        var costs: [Double] = []
        for magnifies in [false, true] {
            let view = SelectionView(size: CGSize(width: 1512, height: 982), scale: 2, frozen: frozen, hint: L.hintCopy, magnifies: magnifies), count = 600
            view.pointerMoved(to: CGPoint(x: 10, y: 10), inside: true)
            CATransaction.flush()
            let begin = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            for step in 0..<count {
                view.showSelection(CGRect(x: 100, y: 100, width: 200 + CGFloat(step), height: 200 + CGFloat(step) / 2))
                CATransaction.flush()
            }
            costs.append(Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - begin) / 1e6 / Double(count))
            view.letGo()
        }
        print(String(format: "not    imlecin bir adımı: büyüteçsiz %.3f ms, büyüteçle %.3f ms işlemci", costs[0], costs[1]))
        // Sixty steps a second then take less than a tenth of one core.
        check(costs[1] < 1.6, "büyüteç 60 karede bir çekirdeğin onda birinden azını kullanıyor (%\(Int((costs[1] * 6).rounded())))")
    }

    /// The one switch in Settings, on preferences of the check's own.
    static func magnifierSwitch() {
        let name = "com.kend.kesit.denetim-\(ProcessInfo.processInfo.processIdentifier)", theirs = AppSettings.defaults
        guard let own = UserDefaults(suiteName: name) else { return check(false, "sınama ayarları açılmadı") }
        AppSettings.defaults = own
        defer {
            AppSettings.defaults = theirs
            own.removePersistentDomain(forName: name)
        }
        func boxes(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(boxes) }
        let settings = SettingsView(), box = boxes(settings).first { $0.title == L.magnifierShows }
        check(AppSettings.magnifier && box?.state == .on, "büyüteç baştan açık")
        check(box?.accessibilityLabel() == "\(L.magnifier): \(L.magnifierShows)" && box?.accessibilityHelp() == L.magnifierHelp, "VoiceOver anahtarın adını ve ne işe yaradığını okuyor")
        func notes(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(notes) }
        check(notes(settings).first { $0.stringValue == L.magnifierHelp }?.isAccessibilityElement() == false, "yardımı iki kez okumuyor")
        box?.performClick(nil)
        let around = SelectionOverlay.Surroundings()
        check(!AppSettings.magnifier && !around.magnifies && boxes(SettingsView()).first { $0.title == L.magnifierShows }?.state == .off, "Ayarlar'dan kapanıyor, sonraki seçim büyüteçsiz")
        box?.performClick(nil)
        check(AppSettings.magnifier && SelectionOverlay.Surroundings().magnifies, "yeniden açılıyor")
    }
}
