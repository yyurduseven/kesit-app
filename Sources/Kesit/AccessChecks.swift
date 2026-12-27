import AppKit
import Carbon.HIToolbox
import KesitCore
import KesitLook

/// A part of the headless check: Kesit without a mouse, without eyes, and for eyes that need more contrast. Nothing is shown
/// and VoiceOver stays off; what it would be told is read here instead (Patience.onSay). Choosing and drawing with the keys are
/// in KeyChecks.swift.
@MainActor
enum AccessChecks {
    static var heard: [String] = []

    static func run(controller: CaptureController, menu: StatusMenu, folder: URL) {
        Patience.onSay = { heard.append($0) }
        cards()
        bar()
        placing()
        area()
        magnifier()
        magnifierSwitch()
        screens()
        windows()
        lastCapture(controller, menu, folder)
        shortcuts()
        writing()
        Patience.onSay = nil
    }

    static func check(_ ok: Bool, _ what: String) { HeadlessCheck.check(ok, what) }

    static func window(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    /// A key as a person presses it: down for who has the keys, and up for who has them then. A repeat comes while it is held.
    static func press(_ code: Int, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false, to who: () -> NSResponder?) {
        if let down = key(code, text, flags, repeats: repeats) { who()?.keyDown(with: down) }
        if !repeats, let up = key(code, text, flags, isUp: true) { who()?.keyUp(with: up) }
    }

    static func key(_ code: Int, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false, isUp: Bool = false) -> NSEvent? {
        NSEvent.keyEvent(with: isUp ? .keyUp : .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                         isARepeat: repeats, keyCode: UInt16(code))
    }

    // MARK: The preview and the notices

    private static func cards() {
        var opened = 0, copied = 0
        let card = PreviewView(content: .init(text: "Bahçe planı", title: "a", detail: "b", note: "c"), hasTextButton: true), window = window(card)
        card.onClick = { opened += 1 }
        card.onText = { copied += 1 }
        let parts = card.accessibilityChildren()?.compactMap { $0 as? NSView } ?? []
        check(card.accessibilityRole() == .group && parts.count == 2 && parts.allSatisfy { $0.accessibilityRole() == .button && $0.accessibilityParent() as? NSView === card },
              "önizleme VoiceOver'da iki ayrı düğme: kart ve yazısını kopyala")
        check(parts.first?.accessibilityLabel() == "a. b. c" && parts.first?.accessibilityValue() as? String == "Bahçe planı" && parts.last?.accessibilityLabel() == L.previewText, "ikisinin de adı var, kopyalanan yazı da okunuyor")
        check(parts.first?.accessibilityPerformPress() == true && opened == 1 && copied == 0 && parts.last?.accessibilityPerformPress() == true && opened == 1 && copied == 1, "her düğme yalnız kendi işini yapıyor")
        let under = parts.map { part in card.accessibilityHitTest(window.convertPoint(toScreen: part.convert(CGPoint(x: part.bounds.midX, y: part.bounds.midY), to: nil))) as? NSView }
        check(under == parts, "VoiceOver imlecin altındaki düğmeyi buluyor")
        check(PreviewView(content: .init(title: "a", detail: "b")).accessibilityChildren()?.count == 1, "düğmesiz önizleme tek düğme")
        let notice = NoticeView(title: "a", detail: "b") {}
        check(notice.accessibilityRole() == .button && notice.accessibilityLabel() == "a. b" && notice.accessibilityChildren()?.isEmpty != false, "bildirim tek düğme, yazısı bir kez okunuyor")
        window.contentView = nil
    }

    // MARK: The drawing's bar

    private static func bar() {
        let picture = Snapshots.desktop(size: CGSize(width: 400, height: 260), scale: 1)
        let view = EditorView(size: CGSize(width: 800, height: 600), image: picture, scale: 1, origin: CGPoint(x: 200, y: 200)), window = window(view), canvas = view.canvas
        view.addToolbar()
        guard let bar = view.subviews.compactMap({ $0 as? ToolbarView }).first else { return check(false, "çizim çubuğu yok") }
        var ended: [Editor.Ending] = []
        view.onEnd = { ended.append($0) }
        window.makeFirstResponder(canvas)
        func press(_ code: Int, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false) { AccessChecks.press(code, text, flags, repeats: repeats) { window.firstResponder } }
        func focused() -> String { (window.firstResponder as? BarButton)?.accessibilityLabel() ?? (window.firstResponder === canvas ? "-" : "?") }
        let tools = Tool.allCases.map(L.tool)
        var way: [String] = []
        for _ in 0..<10 { press(kVK_Tab, "\t"); way.append(focused()) }
        check(way == tools + [L.copy, L.save, L.cancel, "-"], "⇥ çubuğun bütün düğmelerini gezip resme dönüyor (\(way.joined(separator: " ")))")
        press(kVK_Tab, "\t", .shift)
        check(focused() == L.cancel, "⇧⇥ öteki yönden geziyor")

        for _ in 0..<8 { press(kVK_Tab, "\t", .shift) }
        let box = bar.stops[0]
        let ring = bar.subviews.last
        check(focused() == tools[0] && ring?.isHidden == false && ring?.frame == box.frame.insetBy(dx: -2, dy: -2), "seçili düğmenin çevresinde halka var")
        press(kVK_Tab, "\t")
        heard = []
        press(kVK_Space, " ")
        check(canvas.tool == .box && focused() == tools[1] && heard == [tools[1]], "boşluk düğmeye basıyor, odak yerinde kalıyor, araç söyleniyor")
        press(kVK_Tab, "\t")
        press(kVK_Return, "\r", repeats: true)
        press(kVK_Return, "\r")
        check(canvas.tool == .pen && ended.isEmpty, "↩ düğmeye basıyor, çizimi kapatmıyor")
        heard = []
        press(kVK_ANSI_4, "4")
        check(canvas.tool == .text && heard == [L.tool(.text)] && focused() == "-", "sayı tuşları çubukta da araç seçiyor, seçilen söyleniyor, odak resme dönüyor")
        press(kVK_Tab, "\t")
        press(kVK_RightArrow)
        let along = focused()
        press(kVK_LeftArrow)
        check(along == tools[1] && focused() == tools[0], "← ve → çubukta gezdiriyor")

        canvas.add([.box(CGRect(x: 10, y: 10, width: 80, height: 60)), .box(CGRect(x: 60, y: 90, width: 80, height: 60))])
        while focused() != L.undo, focused() != "-" { press(kVK_Tab, "\t") }
        press(kVK_Space, " ")
        let first = (canvas.markCount, focused())
        press(kVK_Space, " ")
        check(first == (1, L.undo) && canvas.markCount == 0 && focused() == "-" && ring?.isHidden == true, "geri alacak bir şey kalmayınca odak resme dönüyor")
        press(kVK_Space, " ")
        check(ended.isEmpty && canvas.isWriting, "fazladan basılan boşluk çizimi bitirmiyor, aracı kullanıyor")
        canvas.commitText()
        press(kVK_Tab, "\t", .shift)
        press(kVK_Tab, "\t", .shift)
        if let down = key(kVK_Return, "\r") { window.firstResponder?.keyDown(with: down) }
        press(kVK_Return, "\r", repeats: true)
        check(ended.isEmpty, "düğme basılıyken bir şey olmuyor, kalanı alttaki uygulamaya gitmesin")
        press(kVK_Space, " ")
        check(ended == [.save], "çubuktan kaydediliyor")
        press(kVK_Escape, "\u{1B}")
        check(focused() == L.save && ended == [.save, .cancel], "⎋ çubuktayken de vazgeçiyor")

        let buttons = bar.subviews.compactMap { $0 as? BarButton }
        let on = buttons.filter { $0.accessibilityRole() == .radioButton }.map { $0.accessibilityValue() as? Int }
        check(bar.accessibilityRole() == .toolbar && bar.accessibilityLabel() == L.drawingTools && on == [0, 0, 0, 1, 0, 0] && buttons.allSatisfy { $0.accessibilityLabel()?.isEmpty == false },
              "VoiceOver çubuğu, düğmelerin adını ve hangi aracın seçili olduğunu okuyor")

        // Whatever color the person has chosen for their Mac.
        let accent = BarButton.accent, ground = Contrast.over(ToolbarView.ground, .white)
        var faint: [String] = []
        for (name, color) in [("mavi", NSColor.systemBlue), ("mor", .systemPurple), ("pembe", .systemPink), ("kırmızı", .systemRed), ("turuncu", .systemOrange), ("sarı", .systemYellow), ("yeşil", .systemGreen), ("gri", .systemGray), ("bu Mac'inki", accent)] {
            BarButton.accent = color
            canvas.tool = .blur
            guard let chosen = buttons.first(where: \.isChosen), let ink = chosen.contentTintColor, let fill = chosen.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)) else { faint.append("\(name): yok"); continue }
            let symbol = Contrast.ratio(ink, fill), shape = Contrast.ratio(fill, ground)
            if symbol < Contrast.mark || shape < Contrast.mark { faint.append(String(format: "%@: simge %.1f, düğme %.1f", name, symbol, shape)) }
        }
        BarButton.accent = accent
        check(faint.isEmpty, "seçili aracın simgesi ve düğmesi her vurgu renginde görünüyor\(faint.isEmpty ? "" : ": \(faint)")")
        window.contentView = nil
    }

    // MARK: A new shortcut

    /// Leaves the shortcuts as they are: nothing here gets as far as new keys.
    private static func shortcuts() {
        let clashes = HotKeys.shared.clashes, action = Action.areaCopy, keys = HotKeys.shared.shortcut(for: action)
        HotKeys.shared.clashes = [:]
        let field = ShortcutField(action: action) {}
        var beeps = 0
        ShortcutField.beep = { beeps += 1 }
        let name = "\(action.name): \(keys.map(HotKeys.spoken) ?? L.none)"
        check(field.accessibilityLabel() == name, "kısayol sözcüklerle okunuyor: \(name)")
        heard = []
        field.performClick(nil)
        check(field.accessibilityLabel() == "\(action.name): \(L.pressKeys)" && heard == [L.pressKeysSpoken], "yeni tuş beklerken VoiceOver'a söyleniyor, adı da değişiyor")
        if let held = key(kVK_Space, " ", repeats: true) { field.pressed(held) }
        check(heard.count == 1 && beeps == 0 && field.note.isHidden, "alanı başlatan boşluk basılı kalınca yanlış tuş sayılmıyor")
        if let letter = key(kVK_ANSI_K, "k") { field.pressed(letter) }
        check(heard.last == L.needsModifierSpoken && beeps == 1 && !field.note.isHidden && field.note.stringValue.contains(L.needsModifier), "tek başına harf: ne eksik olduğu yazılıyor ve söyleniyor")
        heard = []
        if let escape = key(kVK_Escape) { field.pressed(escape) }
        // As the menu bar app answers.
        HotKeys.shared.clashes = [action: .otherApp]
        field.refresh()
        field.refresh()
        check(heard == ["\(name). \(L.takenByApp)"] && field.accessibilityLabel() == heard.first && field.title == keys.map(HotKeys.display) ?? L.none, "bitince kısayol ve varsa sorunu bir kez söyleniyor")
        heard = []
        field.performClick(nil)
        field.stop()
        field.refresh()
        check(heard == [L.pressKeysSpoken], "kullanıcı başka yere geçince bir şey söylenmiyor")
        // The line below the field makes the window taller, and the window has to come back when it goes.
        HotKeys.shared.clashes = [:]
        let owner = SettingsWindow(), window = owner.make()
        func fields(_ view: NSView) -> [ShortcutField] { ((view as? ShortcutField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        func height() -> CGFloat { window.layoutIfNeeded(); return window.contentView?.frame.height ?? 0 }
        let usual = height(), top = window.frame.maxY
        if let row = window.contentView.map(fields)?.first, let letter = key(kVK_ANSI_K, "k"), let escape = key(kVK_Escape) {
            row.performClick(nil)
            row.pressed(letter)
            let taller = height(), stayed = window.frame.maxY == top
            row.pressed(escape)
            check(taller > usual && height() == usual && stayed && window.frame.maxY == top, "not çıkınca Ayarlar aşağı uzuyor, gidince eski boyuna dönüyor (\(usual), \(taller), \(height()))")
        } else { check(false, "Ayarlar'da kısayol alanı yok") }
        // The same in the welcome, whose hint goes when the permission has come.
        let welcome = WelcomeView(), other = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        other.contentView = welcome
        welcome.show(isAllowed: false, wasAsked: true)
        let asked = welcome.frame.height
        welcome.show(isAllowed: true, wasAsked: true)
        check(welcome.frame.height < asked && welcome.frame.size == welcome.fittingSize, "izin gelince karşılama penceresi de kısalıyor (\(asked), \(welcome.frame.height))")
        other.contentView = nil
        owner.close()
        NSApp.mainMenu = nil
        ShortcutField.beep = { NSSound.beep() }
        HotKeys.shared.clashes = clashes
    }

    // MARK: Small writing

    /// Every text of every window and card, light and dark, against what it stands on. The looks with more contrast are in ToneTests:
    /// macOS makes them only while the person has them on.
    private static func writing() {
        let clashes = HotKeys.shared.clashes
        HotKeys.shared.clashes = [.areaCopy: .otherApp, .window: .system, .videoArea: .here]
        let settings = SettingsView(), asked = WelcomeView(), allowed = WelcomeView()
        asked.show(isAllowed: false, wasAsked: true)
        allowed.show(isAllowed: true, wasAsked: true)
        HotKeys.shared.clashes = clashes
        let windows: [NSView] = [settings, asked, allowed]
        let cards: [NSView] = [PreviewView(content: .init(text: "a", title: "b", detail: "c", note: "d"), hasTextButton: true), NoticeView(title: "a", detail: "b") {}, ToolbarView()]
        var seen = 0, faint: Set<String> = []
        func look(_ view: NSView, on ground: NSColor, _ where: String) {
            guard !view.isHidden else { return }
            var text = "", color: NSColor?
            if let field = view as? NSTextField, !field.isEditable { (text, color) = (field.stringValue, field.textColor) }
            if let button = view as? NSButton, !button.isBordered, button.attributedTitle.length > 0 {
                (text, color) = (button.title, button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
            }
            if !text.isEmpty, let color {
                seen += 1
                let ratio = Contrast.ratio(Contrast.over(color, ground), ground)
                if ratio < Contrast.text { faint.insert(String(format: "%.1f %@ (%@)", ratio, String(text.prefix(30)), `where`)) }
            }
            view.subviews.forEach { look($0, on: ground, `where`) }
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                windows.forEach { look($0, on: .windowBackgroundColor, name.rawValue) }
                // Through a card, the brightest thing that can lie behind it.
                cards.forEach { look($0, on: Contrast.over(ToolbarView.ground, .white), "kart") }
            }
        }
        // The gray of a light window before macOS 26.
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { windows.forEach { look($0, on: NSColor(srgbRed: 0.925, green: 0.925, blue: 0.925, alpha: 1), "macOS 15") } }
        check(seen > 150 && faint.isEmpty, "bütün yazıların kontrastı açık ve koyu görünümde en az 4,5 (\(seen) yazı)\(faint.isEmpty ? "" : ": \(faint.sorted())")")
    }
}
