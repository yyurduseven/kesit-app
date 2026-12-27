import AppKit
import KesitCore
import KesitLook

/// The menu bar icon and its menu. While a video records, the icon turns into a red clock and one click stops it.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    var onAction: ((Action) -> Void)?
    var onStop: (() -> Void)?
    var onSettings: (() -> Void)?
    var onRecent: ((Capture) -> Void)?
    /// To draw on the last capture, or to watch it if it is a video.
    var onOpenRecent: ((Capture) -> Void)?
    /// The person wants the captures that couldn't be saved to be saved now.
    var onSaveWaiting: (() -> Void)?

    /// The test runs show their own captures in the menu, not the person's.
    var store = AppSettings.recents
    var openMenu: NSMenu { menu }

    /// macOS remembers the icon's place under this name, and moves it when the person ⌘-drags it.
    private static let placeName = "Kesit"
    private static let placeKey = "NSStatusItem Preferred Position \(placeName)"
    private var item: NSStatusItem
    private let menu = NSMenu()
    private var clock: Timer?
    private var duration: (@MainActor () -> TimeInterval)?

    override init() {
        // Without a wish macOS adds a new icon at the inner end of the row, which on a MacBook can be right under the
        // notch. 0 is the place next to the clock.
        if UserDefaults.standard.object(forKey: Self.placeKey) == nil { UserDefaults.standard.set(0, forKey: Self.placeKey) }
        item = Self.makeItem()
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.button?.setAccessibilityLabel(L.appName)
        showIdle()
    }

    private static func makeItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = placeName
        return item
    }

    /// Takes the icon to the clock's side, whatever macOS remembered.
    func moveNextToClock() {
        guard clock == nil else { return }
        NSStatusBar.system.removeStatusItem(item)
        UserDefaults.standard.set(0, forKey: Self.placeKey)
        item = Self.makeItem()
        item.button?.setAccessibilityLabel(L.appName)
        showIdle()
    }

    /// The screen whose notch covers the icon, if there is one.
    var screenHidingIcon: NSScreen? {
        guard let window = item.button?.window, let iconScreen = window.screen else { return nil }
        return NSScreen.screens.first { screen in
            MenuBarPlace.isUnderNotch(icon: window.frame, iconScreen: iconScreen.frame, screen: screen.frame,
                                      left: screen.auxiliaryTopLeftArea ?? .zero, right: screen.auxiliaryTopRightArea ?? .zero)
        }
    }

    /// Where the pointer can reach the icon: on its own screen, or on one without a notch over it.
    var clickablePlace: CGPoint? {
        guard let window = item.button?.window, let iconScreen = window.screen else { return nil }
        let hiding = screenHidingIcon
        guard let screen = ([iconScreen] + NSScreen.screens).first(where: { $0 != hiding }) else { return nil }
        let place = MenuBarPlace.onScreen(icon: window.frame, iconScreen: iconScreen.frame, screen: screen.frame)
        return CGPoint(x: place.midX, y: place.midY)
    }

    /// The icon in template form, so macOS colors it for the menu bar.
    static func icon() -> NSImage? {
        let image = Bundle.main.image(forResource: "MenuBarIcon") ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: L.appName)
        image?.isTemplate = true
        return image
    }

    private func showIdle() {
        clock?.invalidate()
        clock = nil
        duration = nil
        item.menu = menu
        item.button?.target = nil
        item.button?.action = nil
        item.button?.image = Self.icon()
        item.button?.attributedTitle = NSAttributedString()
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = L.appName
    }

    /// `duration` is asked once a second, only while recording.
    func showRecording(_ duration: @escaping @MainActor () -> TimeInterval) {
        self.duration = duration
        item.menu = nil
        item.button?.target = self
        item.button?.action = #selector(stop)
        item.button?.image = Self.recordingIcon()
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = L.stopRecording(Self.stopShortcut)
        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    /// Either video shortcut stops a recording.
    static var stopShortcut: String? {
        [Action.film, .videoArea, .videoFull].first { ![.otherApp, .here].contains(HotKeys.shared.clashes[$0]) && HotKeys.shared.shortcut(for: $0) != nil }
            .flatMap { HotKeys.shared.shortcut(for: $0) }.map(HotKeys.display)
    }

    private func tick() { item.button?.attributedTitle = Self.time(duration?() ?? 0) }

    func stopShowingRecording() { showIdle() }

    static func time(_ duration: TimeInterval) -> NSAttributedString {
        let seconds = Int(duration)
        let text = seconds >= 3600 ? String(format: " %d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: " %d:%02d", seconds / 60, seconds % 60)
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold), .foregroundColor: Tone.recording,
        ])
    }

    static func recordingIcon() -> NSImage? {
        let image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: L.stopRecording(nil))?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [.white, .systemRed])))
        image?.isTemplate = false
        return image
    }

    @objc private func stop() { onStop?() }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        HotKeys.shared.registerAll()
        fill(menu, recents: store.list(), waiting: store.waitingFiles().count, hasPermission: Permissions.screenRecording)
    }

    /// The small pictures are in memory only while the menu is open.
    func menuDidClose(_ menu: NSMenu) {
        Task {
            menu.items.first { $0.view is RecentsView }?.view = nil
            Memory.releaseSoon()
        }
    }

    private func fill(_ menu: NSMenu, recents: [Capture], waiting: Int, hasPermission: Bool) {
        menu.removeAllItems()
        if !hasPermission {
            let warning = add(L.needsPermission, #selector(grant), symbol: "exclamationmark.triangle.fill", to: menu)
            warning.image = warning.image?.withSymbolConfiguration(.init(paletteColors: [Tone.warning]))
            menu.addItem(.separator())
        }
        for action in Action.groups.joined() {
            if action != .areaCopy, Action.groups.contains(where: { $0.first == action }) { menu.addItem(.separator()) }
            let item = add(action.title, #selector(choose(_:)), symbol: Self.symbol(action), to: menu)
            item.tag = Int(action.rawValue)
            if let shortcut = HotKeys.shared.shortcut(for: action), HotKeys.shared.clashes[action] != .otherApp, HotKeys.shared.clashes[action] != .here,
               let (key, flags) = HotKeys.keyEquivalent(shortcut) {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = flags
            }
        }
        let taken = HotKeys.shared.clashes.filter { $0.value == .otherApp }.keys.sorted { $0.rawValue < $1.rawValue }
            .compactMap { HotKeys.shared.shortcut(for: $0).map(HotKeys.display) }
        if !taken.isEmpty {
            add(L.shortcutsTaken(taken.joined(separator: " ")), #selector(settings), symbol: "exclamationmark.triangle", to: menu)
        }
        menu.addItem(.separator())
        let heading = NSMenuItem(title: recents.isEmpty ? L.noRecents : L.recents, action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        if !recents.isEmpty {
            let strip = NSMenuItem()
            // Those that wait to be saved are in the list on top of its five.
            strip.view = RecentsView(captures: Array(recents.prefix(store.limit)), store: store) { [weak self] capture in
                self?.menu.cancelTracking()
                self?.onRecent?(capture)
            }
            menu.addItem(strip)
        }
        // An item like the others: the arrow keys pass over the pictures, and the preview goes before the keys get to it.
        last = recents.first
        if let last {
            let isVideo = last.kind == .video
            add(isVideo ? L.openLastVideo : L.drawOnLast, #selector(openRecent), symbol: isVideo ? "play.rectangle" : "pencil.tip.crop.circle", to: menu)
        }
        if waiting > 0 {
            let item = add(L.waiting(waiting), #selector(saveWaiting), symbol: "exclamationmark.triangle.fill", to: menu)
            item.image = item.image?.withSymbolConfiguration(.init(paletteColors: [Tone.warning]))
        }
        add(L.openFolder, #selector(openFolder), symbol: "folder", to: menu)
        menu.addItem(.separator())
        let settings = add(L.settings, #selector(settings), symbol: "gearshape", to: menu)
        settings.keyEquivalent = ","
        let quit = add(L.quit, #selector(quit), symbol: nil, to: menu)
        quit.keyEquivalent = "q"
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, symbol: String?, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        menu.addItem(item)
        return item
    }

    private static func symbol(_ action: Action) -> String {
        switch action {
        case .areaCopy: "rectangle.dashed"
        case .areaSave: "square.and.arrow.down"
        case .fullScreen: "display"
        case .window: "macwindow"
        case .videoArea: "rectangle.dashed.badge.record"
        case .videoFull: "record.circle"
        case .text: "text.viewfinder"
        case .film: "sparkles.rectangle.stack"
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        if let action = Action(rawValue: UInt32(sender.tag)) { onAction?(action) }
    }

    /// The newest capture when the menu opened.
    private var last: Capture?
    @objc private func openRecent() { if let last { onOpenRecent?(last) } }

    @objc private func grant(){ _ = Permissions.requireScreenRecording() }
    @objc private func settings() { onSettings?() }
    @objc private func saveWaiting() { onSaveWaiting?() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openFolder() {
        let folder = AppSettings.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

/// The last captures as a row of small pictures inside the menu. A click copies and brings the preview back, from which
/// the file can be dragged; an open menu hands no drags to its views.
final class RecentsView: NSView {
    static let cell = CGSize(width: 58, height: 44)
    /// The self-test follows what reaches the pictures.
    static var trace: (String) -> Void = { _ in }

    init(captures: [Capture], store: RecentCaptures, onPick: @escaping (Capture) -> Void) {
        let gap: CGFloat = 6, side: CGFloat = 14
        super.init(frame: CGRect(x: 0, y: 0, width: 2 * side + 5 * Self.cell.width + 4 * gap, height: Self.cell.height + 10))
        for (index, capture) in captures.enumerated() {
            let cell = RecentCell(capture: capture, store: store) { onPick(capture) }
            cell.frame = CGRect(origin: CGPoint(x: side + CGFloat(index) * (Self.cell.width + gap), y: 5), size: Self.cell)
            addSubview(cell)
        }
    }

    required init?(coder: NSCoder) { nil }
}

private final class RecentCell: NSView {
    private let capture: Capture
    private let onPick: () -> Void
    private var isPressed = false

    init(capture: Capture, store: RecentCaptures, onPick: @escaping () -> Void) {
        self.capture = capture
        self.onPick = onPick
        super.init(frame: CGRect(origin: .zero, size: RecentsView.cell))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = CGColor(gray: 0.5, alpha: 0.18)
        layer?.contentsGravity = .resizeAspect
        // The small picture is there with the capture; only a lost one takes time to make again.
        if let picture = PNG.thumbnail(store.smallPicture(of: capture), side: Thumbnails.side) {
            layer?.contents = picture
        } else {
            Task { [weak self] in self?.layer?.contents = await Thumbnails.picture(of: capture, in: store) }
        }
        if capture.kind == .video {
            let badge = NSImageView(image: NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil) ?? NSImage())
            badge.contentTintColor = .white
            badge.setAccessibilityElement(false)
            badge.frame = CGRect(x: RecentsView.cell.width / 2 - 9, y: RecentsView.cell.height / 2 - 9, width: 18, height: 18)
            addSubview(badge)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        // The play sign on it, in a word.
        setAccessibilityLabel([capture.kind == .video ? L.video : nil, capture.file?.deletingPathExtension().lastPathComponent].compactMap { $0 }.joined(separator: ": "))
        toolTip = capture.file?.lastPathComponent
    }

    required init?(coder: NSCoder) { nil }

    override func accessibilityPerformPress() -> Bool {
        onPick()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.borderWidth = 2
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    /// The menu's window is never the active one, and without this its clicks would only wake it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        RecentsView.trace("basıldı")
    }

    override func mouseUp(with event: NSEvent) {
        RecentsView.trace("bırakıldı")
        guard isPressed else { return }
        isPressed = false
        onPick()
    }
}
