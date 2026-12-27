import AppKit
import Carbon.HIToolbox
import KesitCore

/// A part of the headless check: choosing an area or a window, opening the last capture and drawing on it, all with the keys.
/// Nothing is shown, no key goes to macOS, and the person's pointer and windows play no part (SelectionOverlay.Surroundings).
extension AccessChecks {
    private static func pointer(_ type: NSEvent.EventType, _ at: CGPoint, in view: NSView) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    /// What is said once the keys rest.
    private static func said() -> [String] {
        Patience.sayNow()
        defer { heard = [] }
        return heard
    }

    // MARK: An area on one screen

    static func area() {
        let view = SelectionView(size: CGSize(width: 300, height: 200), scale: 2, frozen: nil, hint: L.hintCopy), window = window(view)
        var chosen: [CGRect] = [], cancelled = 0
        func press(_ code: Int, _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false, times: Int = 1) {
            for _ in 0..<times { AccessChecks.press(code, "", flags, repeats: repeats) { view } }
        }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            guard let event = pointer(type, CGPoint(x: x, y: y), in: view) else { return }
            switch type {
            case .mouseMoved: view.mouseMoved(with: event)
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        func begin(clickTakesAll: Bool = false) {
            view.letGo()
            view.begin(frozen: nil, hint: L.hintCopy)
            view.clickTakesAll = clickTakesAll
            view.onSelect = { chosen.append($0) }
            view.onCancel = { cancelled += 1 }
            view.pointer = { CGPoint(x: 100.2, y: 80.1) }
            (chosen, heard) = ([], [])
        }
        begin()
        check(!view.showsCross && view.accessibilityLabel() == L.hintCopy, "tuşa basılmadan nişan yok, VoiceOver ekranın ne istediğini okuyor")
        press(kVK_RightArrow)
        check(view.aim?.point == CGPoint(x: 100.5, y: 80) && view.showsCross && view.words == L.aim(orAll: false), "ilk ok nişanı imlecin yerinde gösterip 1 piksel taşıyor (\(view.aim?.point ?? .zero))")
        press(kVK_UpArrow, .shift)
        press(kVK_RightArrow, .option)
        check(view.aim?.point == CGPoint(x: 150.5, y: 85), "⇧ ile 10, ⌥ ile 100 piksel")
        press(kVK_LeftArrow, .command)
        press(kVK_Space, .control)
        check(view.aim?.point == CGPoint(x: 150.5, y: 85) && view.aim?.corner == nil, "⌘ ve ⌃ ile basılanlar Kesit'in değil")
        check(said() == [L.placeSpoken(301, 230)] && view.accessibilityValue() as? String == L.placeSpoken(301, 230), "tuşlar durunca nişanın yeri bir kez söyleniyor")

        press(kVK_Return)
        check(chosen.isEmpty && said() == [L.noArea], "alan yokken ↩ bir şey çekmiyor, ne yapılacağı söyleniyor")
        press(kVK_Space)
        press(kVK_Space, repeats: true)
        check(view.aim?.corner == CGPoint(x: 150.5, y: 85) && view.words == L.grow && said() == [L.firstCorner], "boşluk ilk köşeyi koyuyor, basılı kalması bozmuyor")
        press(kVK_Return)
        check(chosen.isEmpty, "büyümemiş alan çekilmiyor")
        heard = []
        press(kVK_RightArrow, .shift, times: 6)
        press(kVK_DownArrow, .shift, repeats: true, times: 4)
        check(view.hole == CGRect(x: 150.5, y: 65, width: 30, height: 20) && view.words == L.takes(L.pixels(60, 40)), "oklar alanı büyütüyor, ölçü yanında (\(view.words ?? "yok"))")
        check(said() == ["\(L.edge(.bottom)). \(L.pixelsSpoken(60, 40))"], "oynayan kenar ve ölçü her tuşta değil, tuşlar durunca söyleniyor")
        press(kVK_Space)
        press(kVK_LeftArrow, .shift)
        check(view.hole == CGRect(x: 145.5, y: 65, width: 35, height: 20) && heard.first == L.otherCorner, "yeniden boşluk öteki köşeyi ele alıyor")
        if let down = key(kVK_Return) { view.keyDown(with: down) }
        press(kVK_Return, repeats: true, times: 5)
        let held = chosen
        if let up = key(kVK_Return, isUp: true) { view.keyUp(with: up) }
        check(held.isEmpty && chosen == [CGRect(x: 145.5, y: 65, width: 35, height: 20)], "↩ tam o alanı alıyor, tuş kalkınca: basılı kalanı alttaki uygulamaya gitmiyor")
        begin()
        view.pointer = { CGPoint(x: 100, y: 200) }
        press(kVK_DownArrow)
        check(view.aim?.point == CGPoint(x: 100, y: 199.5), "imleç en üst kenardayken de nişan onun yerinden başlıyor")

        begin()
        press(kVK_LeftArrow, .option, times: 9)
        press(kVK_UpArrow, .option, times: 9)
        press(kVK_Space)
        press(kVK_RightArrow, .option, times: 9)
        press(kVK_DownArrow, .option, times: 9)
        press(kVK_ANSI_KeypadEnter)
        check(chosen == [view.bounds], "köşeden köşeye bütün ekran seçilebiliyor")
        begin(clickTakesAll: true)
        press(kVK_Return)
        check(chosen == [view.bounds], "tıklamanın bütün ekranı aldığı yerde ↩ de alıyor")
        begin(clickTakesAll: true)
        press(kVK_Space)
        check(heard == [L.firstCorner], "orada da köşe konabiliyor")
        press(kVK_Return)
        check(chosen.isEmpty, "köşe konduktan sonra ↩ bütün ekranı almıyor")
        press(kVK_Escape)
        check(cancelled == 1, "⎋ vazgeçiyor")

        // The pointer after the keys: it takes the corner that moves; a click then takes the area, and a drag begins anew.
        for takesAll in [false, true] {
            begin(clickTakesAll: takesAll)
            press(kVK_Space)
            mouse(.mouseMoved, 101, 81)
            mouse(.leftMouseDown, 101, 81)
            mouse(.leftMouseUp, 101, 81)
            check(chosen.isEmpty && view.aim?.corner == CGPoint(x: 100, y: 80), "köşenin üstünde tıklamak bir şey çekmiyor, köşe duruyor")
            mouse(.mouseMoved, 160, 120)
            check(view.hole == CGRect(x: 100, y: 80, width: 60, height: 40), "köşeyi boşluk koyunca imleç basılı tutmadan alanı büyütüyor")
            mouse(.leftMouseDown, 160, 120)
            mouse(.leftMouseDragged, 161, 120)
            mouse(.leftMouseUp, 161, 120)
            check(chosen == [CGRect(x: 100, y: 80, width: 60, height: 40)], "tıklamak o alanı alıyor\(takesAll ? ", bütün ekranı değil" : "")")
        }
        begin()
        press(kVK_Space)
        mouse(.mouseMoved, 160, 120)
        mouse(.leftMouseDown, 20, 30)
        mouse(.leftMouseDragged, 80, 90)
        check(!view.showsCross && view.aim == nil && view.hole == CGRect(x: 20, y: 30, width: 60, height: 60), "sürüklemeye başlayınca nişan kalkıyor")
        press(kVK_Space)
        press(kVK_Return)
        check(chosen.isEmpty, "sürüklerken tuşlar karışmıyor")
        mouse(.leftMouseUp, 80, 90)
        check(chosen == [CGRect(x: 20, y: 30, width: 60, height: 60)], "sürüklemek eskisi gibi")
        press(kVK_Space)
        view.letGo()
        check(view.aim == nil && !view.showsCross && view.hole == nil && view.accessibilityValue() == nil, "biten seçimden nişan kalmıyor")
        window.contentView = nil
        heard = []
    }

    // MARK: An area on several screens

    static func screens() {
        let all = NSScreen.screens
        guard let home = all.first, let frozen = Snapshots.desktop(size: CGSize(width: 300, height: 200), scale: 1) as CGImage? else { return }
        var place = CGPoint(x: home.frame.minX + 200, y: home.frame.minY + 300), outcome: SelectionOverlay.Outcome?
        let pictures = all.map { _ in Snapshots.frozen(frozen) }
        func open(clickTakesAll: Bool = false) -> SelectionOverlay {
            (outcome, heard) = (nil, [])
            let overlay = SelectionOverlay(mode: .area(hint: L.hintCopy, clickTakesAll: clickTakesAll), around: .init(pointer: { place }, windows: { [] }, isShown: false)) { outcome = $0 }
            for (screen, picture) in zip(all, pictures) { overlay.cover(screen, frozen: picture) }
            return overlay
        }
        func press(_ overlay: SelectionOverlay, _ code: Int, _ flags: NSEvent.ModifierFlags = []) { AccessChecks.press(code, "", flags) { overlay.keyView } }
        var overlay = open()
        check(heard == ["\(L.hintCopy). \(L.aimSpoken(orAll: false))"], "açılınca ne yapılacağı bir kez söyleniyor: \(heard.first ?? "yok")")
        let first = overlay.keyView
        check(first === overlay.views.first && first?.window?.firstResponder === first, "tuşlar imlecin olduğu ekranda")
        press(overlay, kVK_RightArrow, .option)
        let from = first?.aim?.point
        check(from == CGPoint(x: 200 + 100 / home.backingScaleFactor, y: 300), "nişan imlecin yerinden başlıyor")

        // A nudge doesn't count, a real move does.
        place.x += 2
        if let first, let nudge = pointer(.mouseMoved, CGPoint(x: 202, y: 300), in: first) { first.mouseMoved(with: nudge) }
        check(first?.aim?.point == from, "masa sarsılınca nişan yerinde kalıyor")
        for _ in 0..<4 {
            press(overlay, kVK_DownArrow)
            place.x += 2
            if let first, let nudge = pointer(.mouseMoved, CGPoint(x: place.x, y: 300), in: first) { first.mouseMoved(with: nudge) }
        }
        check(first?.aim != nil, "tuşların arasındaki küçük oynamalar birikmiyor")
        place.x += 20
        if let first, let move = pointer(.mouseMoved, CGPoint(x: 222, y: 300), in: first) { first.mouseMoved(with: move) }
        check(first?.aim == nil && first?.words == L.hintCopy, "fare gerçekten kımıldayınca söz yine imleçte")

        var seen: [ObjectIdentifier] = [], spoken: [String] = []
        for _ in all {
            heard = []
            press(overlay, kVK_Tab)
            overlay.keyView.map { seen.append(ObjectIdentifier($0)) }
            spoken += heard
        }
        check(Set(seen).count == all.count && overlay.keyView === first && overlay.views.filter(\.showsCross).count == 1, "⇥ bütün ekranları gezip başa dönüyor, nişan hep tek ekranda (\(seen.count))")
        check(spoken.count == all.count && (all.count == 1 || spoken.allSatisfy { said in (1...all.count).contains { said.hasPrefix(L.screenSpoken($0, of: all.count)) } }), "hangi ekrana geçildiği söyleniyor: \(spoken.first ?? "yok")")
        press(overlay, kVK_Tab, .shift)
        let last = overlay.keyView
        check(all.count == 1 || last !== first, "⇧⇥ öteki yönden")
        let start = last?.aim?.point ?? .zero, middle = CGPoint(x: (last?.bounds.midX ?? 0).rounded(), y: (last?.bounds.midY ?? 0).rounded())
        check(all.count == 1 || hypot(start.x - middle.x, start.y - middle.y) < 2, "yeni ekranda nişan ortadan başlıyor")
        press(overlay, kVK_Space)
        press(overlay, kVK_RightArrow, .option)
        press(overlay, kVK_UpArrow, .option)
        press(overlay, kVK_Return)
        if case let .area(screen, rect, picture)? = outcome {
            let side = 100 / screen.backingScaleFactor, index = all.firstIndex(of: screen) ?? 0
            check(rect == CGRect(x: start.x, y: start.y, width: side, height: side) && picture.surface === pictures[index].surface && !overlay.isOpen, "↩ o ekranın o alanını veriyor")
        } else { check(false, "↩ alan vermedi") }

        overlay = open(clickTakesAll: true)
        press(overlay, kVK_Return)
        if case let .area(screen, rect, _)? = outcome { check(rect == CGRect(origin: .zero, size: screen.frame.size) && screen == home, "tanıtım videosunda ↩ bütün ekranı seçiyor") } else { check(false, "↩ bütün ekranı vermedi") }
        overlay = open()
        press(overlay, kVK_RightArrow)
        heard = []
        press(overlay, kVK_Escape)
        Patience.sayNow()
        if case .cancelled? = outcome { check(!overlay.isOpen && heard.isEmpty, "⎋ bütün ekranlarda vazgeçiyor, sonradan bir şey söylenmiyor") } else { check(false, "⎋ vazgeçmedi") }

        // The pointer strays onto another screen while the area with its corner is on this one.
        if all.count > 1 {
            func stray(_ click: [NSEvent.EventType]) -> (home: SelectionView, other: SelectionView) {
                place = CGPoint(x: home.frame.minX + 200, y: home.frame.minY + 300)
                overlay = open(clickTakesAll: true)
                let (one, two) = (overlay.views[0], overlay.views[1])
                press(overlay, kVK_Space)
                let there = all[1].frame
                place = CGPoint(x: there.midX, y: there.midY)
                let at = CGPoint(x: there.width / 2, y: there.height / 2)
                if let move = pointer(.mouseMoved, at, in: two) { two.mouseMoved(with: move) }
                for type in click {
                    guard let event = pointer(type, type == .leftMouseDown ? at : CGPoint(x: at.x + (click.count > 2 ? 90 : 0), y: at.y + (click.count > 2 ? 60 : 0)), in: two) else { continue }
                    switch type {
                    case .leftMouseDown: two.mouseDown(with: event)
                    case .leftMouseDragged: two.mouseDragged(with: event)
                    default: two.mouseUp(with: event)
                    }
                }
                return (one, two)
            }
            let edge = Geometry.snapped(CGPoint(x: all[1].frame.midX - home.frame.minX, y: all[1].frame.midY - home.frame.minY), in: home.frame.size, scale: home.backingScaleFactor)
            let area = Geometry.rect(from: CGPoint(x: 200, y: 300), to: edge)
            var views = stray([])
            check(views.home.aim?.rect == area && views.other.aim == nil && views.other.words == nil && overlay.keyView === views.home, "imleç öteki ekrana kaçınca alan kendi ekranında, kenarda bekliyor (\(views.home.aim?.rect ?? .zero))")
            overlay.cancel()
            if area.width >= 3, area.height >= 3 {
                views = stray([.leftMouseDown, .leftMouseUp])
                if case let .area(screen, rect, _)? = outcome { check(screen == home && rect == area, "orada tıklamak da o alanı alıyor, öteki ekranı değil") } else { check(false, "öteki ekranda tıklamak alanı almadı") }
            }
            views = stray([.leftMouseDown, .leftMouseDragged, .leftMouseUp])
            if case let .area(screen, rect, _)? = outcome { check(screen == all[1] && rect.size == CGSize(width: 90, height: 60) && views.home.aim == nil, "orada sürüklemek yeni bir alan başlatıyor") } else { check(false, "öteki ekranda sürüklemek alan vermedi") }
        }
        heard = []
    }

    // MARK: A window

    static func windows() {
        guard let home = NSScreen.screens.first else { return }
        func window(_ id: CGWindowID, _ app: String, _ title: String, _ x: CGFloat, _ y: CGFloat) -> ListedWindow {
            ListedWindow(id: id, appName: app, title: title, frame: CGRect(x: home.frame.minX + x, y: home.frame.minY + y, width: 300, height: 200))
        }
        var list = [window(1, "Bahçe", "Plan", 100, 100), window(2, "Hava", "", 450, 100), window(3, "Bahçe", "Fideler", 120, 130)]
        var place = CGPoint(x: home.frame.minX + 500, y: home.frame.minY + 150), outcome: SelectionOverlay.Outcome?
        func open() -> SelectionOverlay {
            (outcome, heard) = (nil, [])
            let overlay = SelectionOverlay(mode: .window, around: .init(pointer: { place }, windows: { list }, isShown: false)) { outcome = $0 }
            NSScreen.screens.forEach { overlay.cover($0, frozen: nil) }
            return overlay
        }
        func press(_ overlay: SelectionOverlay, _ code: Int, _ flags: NSEvent.ModifierFlags = []) { AccessChecks.press(code, "", flags) { overlay.keyView } }
        func taken() -> CGWindowID? { if case let .window(window, screen)? = outcome, screen == home { window.id } else { nil } }
        var overlay = open(), view = overlay.views[0]
        check(heard == ["\(L.hintWindow). \(L.windowsSpoken). Hava"] && view.words == "Hava · \(L.hintWindow)", "pencere seçimi: nasıl gezileceği ve imlecin altındaki söyleniyor")
        check(!heard.joined().contains(".."), "cümleler arasında çift nokta yok")
        heard = []
        press(overlay, kVK_Tab)
        check(view.hole == CGRect(x: 120, y: 130, width: 300, height: 200) && view.words == L.takes("Bahçe: Fideler"), "⇥ arkadaki pencereye geçiyor, adı üstünde (\(view.words ?? "yok"))")
        check(said() == [L.windowSpoken("Bahçe: Fideler", 3, of: 3)], "adı ve sırası söyleniyor")
        if let nudge = pointer(.mouseMoved, CGPoint(x: 500, y: 150), in: view) { view.mouseMoved(with: nudge) }
        check(view.hole == CGRect(x: 120, y: 130, width: 300, height: 200), "duran imleç seçimi geri almıyor")
        press(overlay, kVK_RightArrow)
        check(view.words == L.takes("Bahçe: Plan"), "sondan sonra başa dönüyor, oklar da geziyor")
        press(overlay, kVK_UpArrow)
        press(overlay, kVK_Tab, .shift)
        check(view.words == L.takes("Hava"), "⇧⇥ ve ↑ geri gidiyor")
        press(overlay, kVK_DownArrow)
        press(overlay, kVK_Return)
        check(taken() == 3, "↩ gezilen pencereyi seçiyor (\(taken() ?? 0))")

        overlay = open()
        press(overlay, kVK_Return)
        check(taken() == 2, "tuşla gezmeden ↩ imlecin altındakini seçiyor")

        overlay = open()
        view = overlay.views[0]
        press(overlay, kVK_Tab)
        list.removeLast()
        press(overlay, kVK_Return)
        check(outcome == nil && view.words == L.takes("Bahçe: Plan"), "seçilmişken kapanan pencere çekilmiyor, öndeki gösteriliyor")
        press(overlay, kVK_Space)
        check(taken() == 1, "boşluk da seçiyor")

        overlay = open()
        view = overlay.views[0]
        press(overlay, kVK_Tab)
        place.x -= 300
        if let move = pointer(.mouseMoved, CGPoint(x: 200, y: 150), in: view) { view.mouseMoved(with: move) }
        check(view.words == "Bahçe · \(L.hintWindow)", "fare kımıldayınca yine imlecin altındaki")
        if let click = pointer(.leftMouseDown, CGPoint(x: 200, y: 150), in: view) { view.mouseDown(with: click) }
        check(taken() == 1, "tıklamak eskisi gibi")

        list = []
        overlay = open()
        heard = []
        press(overlay, kVK_Tab)
        press(overlay, kVK_Return)
        check(outcome == nil && heard == [L.noWindows, L.noWindows], "hiç pencere yoksa söyleniyor")
        overlay.cancel()
        let long = ListedWindow(id: 9, appName: "Bahçe", title: String(repeating: "uzun ", count: 40), frame: .zero)
        check(long.name.count < 60 && long.name.hasSuffix("…") && ListedWindow(id: 9, appName: "Hava", title: "Hava", frame: .zero).name == "Hava", "uzun başlık kısalıyor, uygulamanın adı iki kez yazılmıyor")
        heard = []
    }

    // MARK: The last capture, from the menu

    static func lastCapture(_ controller: CaptureController, _ menu: StatusMenu, _ folder: URL) {
        let theirs = (menu.store, menu.onOpenRecent, controller.onFailure, controller.open)
        defer { (menu.store, menu.onOpenRecent, controller.onFailure, controller.open) = theirs }
        let store = RecentCaptures(folder: folder.appendingPathComponent("son-menu", isDirectory: true)), file = folder.appendingPathComponent("son.mp4")
        try? Data([1]).write(to: file)
        menu.store = store
        var asked: [Capture] = []
        menu.onOpenRecent = { asked.append($0) }
        func item(_ title: String) -> NSMenuItem? {
            menu.menuNeedsUpdate(menu.openMenu)
            return menu.openMenu.items.first { $0.title == title }
        }
        check(item(L.drawOnLast) == nil && item(L.openLastVideo) == nil, "çekim yokken menüde son çekim maddesi yok")
        let image = Capture(kind: .image, cached: file), video = Capture(kind: .video, saved: file)
        for (capture, title, other) in [(image, L.drawOnLast, L.openLastVideo), (video, L.openLastVideo, L.drawOnLast)] {
            store.keep(capture)
            guard let entry = item(title) else { check(false, "menüde \(title) yok"); continue }
            // The arrow keys stop at an item that is on and has no view of its own.
            let place = menu.openMenu.index(of: entry), above = place > 0 ? menu.openMenu.item(at: place - 1)?.view : nil
            check(entry.isEnabled && entry.view == nil && entry.image != nil && above is RecentsView && !menu.openMenu.items.contains { $0.title == other }, "menüde şeridin altında: \(title)")
            menu.openMenu.performActionForItem(at: place)
            check(asked.last == capture, "\(title) son çekimi açıyor")
        }
        var failed: [String] = [], opened: [URL] = []
        controller.onFailure = { failed.append($0) }
        controller.open = { opened.append($0) }
        controller.openRecent(video)
        check(opened == [file] && failed.isEmpty, "son video açılıyor")
        for kind in [Capture.Kind.image, .video] { controller.openRecent(Capture(kind: kind, saved: folder.appendingPathComponent("tasindi.png"))) }
        check(failed == [L.recentGone, L.recentGone] && opened.count == 1 && controller.editorProcess == nil, "dosyası giden son çekim açılmıyor, söyleniyor")
        // The small pictures aren't needed any more.
        menu.openMenu.removeAllItems()
    }

    // MARK: Marks

    static func placing() {
        let picture = Snapshots.desktop(size: CGSize(width: 400, height: 260), scale: 2)
        let view = EditorView(size: CGSize(width: 800, height: 600), image: picture, scale: 2, origin: CGPoint(x: 200, y: 200)), window = window(view), canvas = view.canvas
        view.addToolbar()
        var ended: [Editor.Ending] = []
        view.onEnd = { ended.append($0) }
        window.makeFirstResponder(canvas)
        func press(_ code: Int, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false, times: Int = 1) {
            for _ in 0..<times { AccessChecks.press(code, text, flags, repeats: repeats) { window.firstResponder } }
        }
        func command(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags = []) { if let event = key(code, text, flags.union(.command)) { _ = view.performKeyEquivalent(with: event) } }
        func pixels() -> Data? { canvas.flattened()?.dataProvider?.data as Data? }
        let clear = pixels()
        heard = []
        command(kVK_ANSI_Z, "z")
        command(kVK_ANSI_Z, "z", .shift)
        check(heard.isEmpty, "geri alacak ya da yineleyecek bir şey yokken bir şey söylenmiyor")
        press(kVK_RightArrow)
        check(view.guideText == L.place(.arrow) && canvas.draft == nil, "eldeki işaret yokken ok tuşu ne yapılacağını yazıyor")
        press(kVK_ANSI_2, "2")
        check(view.guideText == L.place(.box), "araç değişince satır da değişiyor")
        heard = []
        press(kVK_Space, " ")
        press(kVK_Space, " ", repeats: true)
        check(canvas.draft == .box(CGRect(x: 240, y: 170, width: 320, height: 180)) && canvas.isHeld && canvas.markCount == 0, "boşluk kutuyu resmin ortasına koyuyor")
        check(view.guideText == L.hold(.box) && heard == ["\(L.tool(.box)). \(L.holdSpoken(.box))"], "elde tutulduğu yazılıyor ve söyleniyor")
        heard = []
        press(kVK_LeftArrow, times: 3)
        press(kVK_DownArrow, "", .shift, repeats: true)
        check(canvas.draft == .box(CGRect(x: 234, y: 190, width: 320, height: 180)), "oklar ekranda 1 nokta, ⇧ ile 10 nokta taşıyor")
        check(said() == [L.placeSpoken(234, 190)], "yeri tuşlar durunca bir kez söyleniyor")
        press(kVK_RightArrow, "", [.option, .shift])
        press(kVK_UpArrow, "", .option)
        check(canvas.draft == .box(CGRect(x: 234, y: 190, width: 340, height: 178)) && said() == [L.pixelsSpoken(340, 178)], "⌥ ile oklar boyutunu değiştiriyor")
        press(kVK_Return, "\r", repeats: true)
        let isStillHeld = canvas.isHeld
        press(kVK_Return, "\r")
        check(isStillHeld && canvas.markCount == 1 && !canvas.isHeld && canvas.draft == nil && ended.isEmpty && view.guideText == L.another, "↩ işareti bitiriyor, çizimi kapatmıyor")
        check(heard == ["\(L.markDone). \(L.marks(1))"] && canvas.accessibilityValue() as? String == L.marks(1), "kaç işaret olduğu söyleniyor")

        press(kVK_ANSI_6, "6")
        press(kVK_Space, " ")
        heard = []
        press(kVK_Escape, "\u{1B}")
        press(kVK_Escape, "\u{1B}", repeats: true)
        check(canvas.markCount == 1 && canvas.draft == nil && ended.isEmpty && heard == ["\(L.markRemoved). \(L.marks(1))"], "⎋ yalnız eldeki işareti siliyor")
        press(kVK_Space, " ")
        command(kVK_ANSI_Z, "z")
        check(canvas.markCount == 1 && canvas.draft == nil && view.guideText == L.place(.blur), "⌘Z de eldekini bırakıyor, öncekine dokunmuyor")
        command(kVK_ANSI_Z, "z", .shift)
        check(canvas.markCount == 2, "⌘⇧Z onu geri getiriyor")
        press(kVK_Space, " ")
        command(kVK_ANSI_Z, "z", .shift)
        check(canvas.isHeld && canvas.markCount == 2 && view.guideText == L.hold(.blur), "elde işaret varken ⌘⇧Z hiçbir şeyi bozmuyor")
        press(kVK_Escape, "\u{1B}")
        command(kVK_ANSI_Z, "z")
        check(canvas.markCount == 1 && ended.isEmpty, "satır ne diyorsa o: ⎋ yalnız eldekini sildi")

        // Whatever comes next, what is seen on the picture stays on it.
        press(kVK_Space, " ")
        press(kVK_ANSI_1, "1")
        check(canvas.markCount == 2 && canvas.tool == .arrow && !canvas.isHeld, "araç değişince eldeki işaret bitiyor")
        press(kVK_Space, " ")
        press(kVK_Tab, "\t")
        check(canvas.markCount == 3 && window.firstResponder is BarButton && view.guideText == nil, "⇥ ile çubuğa geçince de")
        press(kVK_Tab, "\t", .shift)
        check(window.firstResponder === canvas && view.guideText == L.place(.arrow), "resme dönünce ne yapılacağı yazıyor")
        press(kVK_ANSI_5, "5")
        press(kVK_Space, " ")
        canvas.finishMark()
        check(canvas.markCount == 4 && pixels() != clear, "kopyalanan ve kaydedilen resimde eldeki işaret de var")

        // A text is typed first and moved then.
        press(kVK_ANSI_4, "4")
        heard = []
        press(kVK_Space, " ")
        let writer = window.firstResponder as? NSTextView
        check(canvas.isWriting && writer != nil && view.guideText == L.writing && heard == [L.writingSpoken], "yazı aracında boşluk yazma alanını açıyor")
        writer?.insertText("Bunu taşı", replacementRange: NSRange(location: 0, length: 0))
        if let writer { _ = canvas.textView(writer, doCommandBy: #selector(NSResponder.insertNewline(_:))) }
        let typed = canvas.draft
        if case .text("Bunu taşı", _)? = typed { check(canvas.isHeld && canvas.markCount == 4 && view.guideText == L.hold(.text) && window.firstResponder === canvas, "↩ yazıyı bitirip tuşların eline veriyor") } else { check(false, "yazı elde değil: \(String(describing: typed))") }
        press(kVK_UpArrow, "", .shift)
        press(kVK_RightArrow, "", .option)
        if case let .text(_, before)? = typed, case let .text(_, after)? = canvas.draft { check(after == CGPoint(x: before.x, y: before.y - 20), "yazı taşınıyor, boyu değişmiyor") } else { check(false, "yazı kayboldu") }
        press(kVK_Return, "\r")
        check(canvas.markCount == 5 && ended.isEmpty, "yazı yerinde kalıyor")
        press(kVK_Space, " ")
        (window.firstResponder as? NSTextView)?.insertText("yarım", replacementRange: NSRange(location: 0, length: 0))
        canvas.undo()
        check(canvas.markCount == 5 && view.guideText == L.place(.text) && window.firstResponder === canvas, "yazarken Geri Al düğmesi yazıyı kaldırıyor, satır da değişiyor")
        press(kVK_Space, " ")
        if let empty = window.firstResponder as? NSTextView { _ = canvas.textView(empty, doCommandBy: #selector(NSResponder.cancelOperation(_:))) }
        check(canvas.markCount == 5 && !canvas.isHeld && window.firstResponder === canvas && ended.isEmpty, "yazarken ⎋ yalnız yazıyı bırakıyor")

        press(kVK_ANSI_3, "3")
        heard = []
        press(kVK_Space, " ")
        check(canvas.draft == nil && view.guideText == L.place(.pen) && heard == [L.place(.pen)], "kalemin fare istediği söyleniyor")

        // From the bar: a tool that is chosen already is used by the next press.
        press(kVK_Tab, "\t")
        press(kVK_Space, " ")
        check(canvas.tool == .arrow && !canvas.isHeld && window.firstResponder is BarButton && view.guideText == L.place(.arrow), "çubuktan araç seçilince sonraki adım yazıyor")
        press(kVK_Space, " ")
        check(canvas.isHeld && window.firstResponder === canvas, "seçili araca yeniden basınca işaret ortaya geliyor")
        if let down = pointer(.leftMouseDown, canvas.convert(CGPoint(x: 30, y: 30), to: nil), in: canvas) { canvas.mouseDown(with: down) }
        if let up = pointer(.leftMouseUp, canvas.convert(CGPoint(x: 30, y: 30), to: nil), in: canvas) { canvas.mouseUp(with: up) }
        check(canvas.markCount == 6 && !canvas.isHeld && view.guideText == nil, "fareyle çizmeye geçince eldeki işaret bitiyor, satır kalkıyor")
        heard = []
        command(kVK_ANSI_Z, "z")
        check(canvas.markCount == 5 && heard == ["\(L.undone). \(L.marks(5))"], "geri alınca kaç işaret kaldığı söyleniyor")
        if let down = key(kVK_Return, "\r") { canvas.keyDown(with: down) }
        press(kVK_Return, "\r", repeats: true, times: 3)
        let early = ended
        if let up = key(kVK_Return, "\r", isUp: true) { canvas.keyUp(with: up) }
        check(early.isEmpty && ended == [.copy], "elde işaret yokken ↩ kopyalıyor, tuş kalkınca")

        // Every line fits beside the bar, on the smallest screen a Mac has, and lies on neither the bar nor the picture; only a
        // picture as tall as the screen leaves no other place.
        for (size, part, origin) in [(CGSize(width: 1024, height: 640), CGSize(width: 1024, height: 640), nil), (CGSize(width: 1512, height: 982), CGSize(width: 1512, height: 982), nil),
                                     (CGSize(width: 1024, height: 640), CGSize(width: 400, height: 300), CGPoint(x: 10, y: 5)), (CGSize(width: 1024, height: 640), CGSize(width: 400, height: 300), CGPoint(x: 600, y: 330))] as [(CGSize, CGSize, CGPoint?)] {
            let view = EditorView(size: size, image: Snapshots.desktop(size: part, scale: 1), scale: 1, origin: origin)
            view.addToolbar()
            let bar = view.subviews.compactMap { $0 as? ToolbarView }.first?.frame ?? .zero
            var wrong: [String] = []
            for tool in Tool.allCases { for text in [L.place(tool), L.hold(tool), L.writing, L.another] {
                view.canvas.onGuide?(text)
                guard let line = view.subviews.compactMap({ $0 as? GuideLine }).first, view.bounds.contains(line.frame), !line.frame.intersects(bar), !line.frame.intersects(view.canvas.frame) else { wrong.append(text); continue }
            } }
            check(wrong.isEmpty, "tuş satırı \(Int(size.width)) × \(Int(size.height)) ekrana sığıyor, \(origin.map { "yeri \(Int($0.x)) \(Int($0.y)) olan" } ?? "bütün") resmi örtmüyor\(wrong.isEmpty ? "" : ": \(wrong)")")
        }
        window.contentView = nil
        heard = []
    }
}
