import AppKit
import KesitCore

/// A borderless panel over a whole screen. It takes the keyboard without making Kesit the active app, so the app in
/// front stays in front.
class OverlayPanel: NSPanel {
    init(screen: NSScreen, level: NSWindow.Level) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        // Captures are sRGB. In a window of the same space nothing is converted here (the conversion tables would stay
        // in memory for good); the window server matches the display's colors.
        colorSpace = .sRGB
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
}

/// Choosing what to capture. For an area, every screen freezes and one drag marks it; for a window, the one under the
/// pointer lights up and a click takes it. Escape or a right click cancels.
///
/// The keys do all of it too. For an area the arrows move a crosshair of their own by a pixel, by ten with ⇧ and by a hundred
/// with ⌥; space sets the first corner, ↩ takes the area, and ⇥ goes to the next screen. For a window ⇥ or an arrow goes to
/// the next one, front to back, and ↩ takes it. Whichever moved last leads, the keys or the pointer.
@MainActor
final class SelectionOverlay {
    enum Mode {
        /// `clickTakesAll`: a click without a drag chooses the whole screen. `isEven`: for a video, whose sides are even.
        case area(hint: String, clickTakesAll: Bool = false, isEven: Bool = false)
        case window
    }

    enum Outcome {
        /// `rect` is in the screen's own points; `frozen` is the whole screen as it was.
        case area(screen: NSScreen, rect: CGRect, frozen: FrozenScreen)
        case window(ListedWindow, screen: NSScreen)
        case cancelled
    }

    private let mode: Mode
    private var panels: [(screen: NSScreen, panel: OverlayPanel, view: SelectionView, window: Ready)] = []
    private var windows: [ListedWindow] = []
    private var hovered: ListedWindow?
    private var completion: ((Outcome) -> Void)?
    private var layout: LayoutWatch?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// The screen that gets the keys, as its place in `panels`.
    private var current = 0
    /// Where the pointer was when the keys took over; nil while it leads.
    private var pointerRested: CGPoint?

    /// What a selection asks of the Mac. The headless check brings its own and shows nothing.
    @MainActor
    struct Surroundings {
        var pointer: @MainActor () -> CGPoint = { NSEvent.mouseLocation }
        var windows: @MainActor () -> [ListedWindow] = { ListedWindow.onScreen() }
        var isShown = true
        var magnifies = AppSettings.magnifier
    }

    private let around: Surroundings

    init(mode: Mode, around: Surroundings = .init(), completion: @escaping (Outcome) -> Void) {
        self.mode = mode
        self.around = around
        self.completion = completion
        if case .window = mode { windows = around.windows() }
        guard around.isShown else { return }
        HotKeys.shared.listenForEscape { [weak self] in self?.cancel() }
        layout = LayoutWatch { [weak self] in self?.cancel() }
        // What was frozen before the screen was locked or slept is not what the person comes back to.
        let workspace = NSWorkspace.shared.notificationCenter
        listen(workspace, NSWorkspace.screensDidSleepNotification) { $0.cancel() }
        listen(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.cancel() }
        listen(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked")) { $0.cancel() }
        guard case .window = mode else { return }
        // Nothing is frozen while a window is picked: ⌘Tab or another space brings other windows to the front.
        listen(workspace, NSWorkspace.didActivateApplicationNotification) { $0.lookAgain() }
        listen(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.lookAgain() }
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name, _ then: @escaping @MainActor (SelectionOverlay) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { then(self) } }
        }))
    }

    /// Shows one overlay far off every screen, once at launch: what AppKit and Core Animation load for the first one is
    /// then there when the person asks.
    static func warmUp(with blank: FrozenScreen, scale: CGFloat, step: (SelectionTiming.Step) -> Void = { _ in }) {
        let size = CGSize(width: CGFloat(blank.width) / scale, height: CGFloat(blank.height) / scale)
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -40_000, y: -40_000), size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.colorSpace = .sRGB
        let view = SelectionView(size: size, scale: scale, frozen: blank, hint: L.hintCopy)
        panel.contentView = view
        panel.orderFrontRegardless()
        step(.window)
        CATransaction.flush()
        step(.show)
        view.letGo()
        panel.contentView = nil
        panel.close()
    }

    // MARK: Windows made ahead

    /// Making a window is 3 ms of work, but macOS answers only after 10 to 95 ms, and that was the wait before every
    /// selection. So each screen's window is made once, waits out of sight without a picture, and is used again.
    private struct Ready {
        let panel: OverlayPanel
        let view: SelectionView
        let frame: CGRect
        let scale: CGFloat

        @MainActor
        init(_ screen: NSScreen) {
            (frame, scale) = (screen.frame, screen.backingScaleFactor)
            panel = OverlayPanel(screen: screen, level: .screenSaver)
            // Else macOS may take it to another display when its own goes, and leave it there when that comes back.
            panel.isMovable = false
            view = SelectionView(size: screen.frame.size, scale: scale)
            panel.contentView = view
            // Else the window itself would get the keys, and keep them.
            panel.makeFirstResponder(view)
        }

        @MainActor
        func fits(_ screen: NSScreen) -> Bool { frame == screen.frame && scale == screen.backingScaleFactor && panel.frame == screen.frame }

        @MainActor
        func close() {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
    }

    private static var ready: [CGDirectDisplayID: Ready] = [:]

    /// Makes the windows that are missing, and new ones where the screens have changed. Called when nobody waits: at
    /// launch, and after the screens woke or changed. A selection in between makes its own.
    static func makeReady() {
        let screens = Dictionary(NSScreen.screens.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, window) in ready where screens[id].map(window.fits) != true {
            window.close()
            ready[id] = nil
        }
        for (id, screen) in screens where ready[id] == nil { ready[id] = Ready(screen) }
    }

    /// For the test runs.
    static var readyCount: Int { ready.count }
    static var readyPanels: [OverlayPanel] { ready.values.map(\.panel) }

    /// Until something was chosen or put away.
    var isOpen: Bool { completion != nil }

    /// Whether a click at a point would land on the overlay, for the self-test.
    func isOnTop(at point: CGPoint) -> Bool {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        return panels.contains { $0.panel.windowNumber == number }
    }

    /// Covers one screen. Each appears as soon as its picture is there. `step` hears when the window is made and shown.
    func cover(_ screen: NSScreen, frozen: FrozenScreen?, step: (SelectionTiming.Step) -> Void = { _ in }) {
        guard completion != nil else { return }
        // Taken out while it is in use: whatever happens to this selection, the next one can't meet half of it.
        var window: Ready
        if !around.isShown {
            window = Ready(screen)
            fill(window, screen, frozen)
        } else if let waiting = Self.ready.removeValue(forKey: screen.displayID), waiting.fits(screen) {
            window = waiting
            fill(window, screen, frozen)
            window.panel.orderFrontRegardless()
            // Should one that has waited not come up where the person is, a new one does.
            if !(window.panel.isVisible && window.panel.isOnActiveSpace) {
                Log.app.error("The waiting window of display \(screen.displayID) didn't come up; made a new one")
                window.view.letGo()
                window.close()
                window = Ready(screen)
                fill(window, screen, frozen)
                window.panel.orderFrontRegardless()
            }
        } else {
            window = Ready(screen)
            fill(window, screen, frozen)
            window.panel.orderFrontRegardless()
        }
        let panel = window.panel, view = window.view
        let pointerIsHere = NSMouseInRect(around.pointer(), screen.frame, false), isFirst = panels.isEmpty
        panels.append((screen, panel, view, window))
        // Not away from a screen the person has gone to with the keys while this one was on its way.
        if isFirst || pointerIsHere && pointerRested == nil { giveKeys(to: panels.count - 1) }
        view.pointerMoved(to: local(around.pointer(), screen), inside: pointerIsHere && pointerRested == nil)
        if case .window = mode { hover() }
        step(.window)
        CATransaction.flush()
        step(.show)
        if isFirst { tell() }
    }

    private func local(_ point: CGPoint, _ screen: NSScreen) -> CGPoint { CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY) }

    private func giveKeys(to index: Int) {
        current = index
        if around.isShown { panels[index].panel.makeKey() }
    }

    /// What stands beside the pointer, and how it goes without one, for who can't see it.
    private func tell() {
        switch mode {
        case let .area(hint, clickTakesAll, _): Patience.say([hint, L.aimSpoken(orAll: clickTakesAll)])
        case .window: Patience.say([L.hintWindow, L.windowsSpoken, hovered?.name])
        }
    }

    /// Everything a window needs for this selection, before it shows.
    private func fill(_ window: Ready, _ screen: NSScreen, _ frozen: FrozenScreen?) {
        let view = window.view
        view.begin(frozen: frozen, hint: hint, magnifies: around.magnifies)
        view.onCancel = { [weak self] in self?.cancel() }
        view.onStep = { [weak self] in self?.go(by: $0) }
        view.onKeys = { [weak self] in self?.keysLead() }
        view.pointerLeads = { [weak self, weak view] deed in view.map { self?.pointerLeads(deed, in: $0) ?? true } ?? true }
        view.pointer = { [weak self] in self.map { $0.local($0.around.pointer(), screen) } }
        view.onClickElsewhere = { [weak self, weak view] in if let view { self?.takeAreaElsewhere(than: view) } }
        switch mode {
        case let .area(_, clickTakesAll, isEven):
            view.clickTakesAll = clickTakesAll
            view.isEven = isEven
            view.onSelect = { [weak self] rect in
                guard let frozen else { return }
                self?.finish(.area(screen: screen, rect: rect, frozen: frozen))
            }
        case .window:
            view.selectsArea = false
            view.onMove = { [weak self] in
                guard let self else { return }
                // ⌘` or a new window of the same app tells nobody. Listing takes 6 ms: often enough, but not at every step.
                if looked.duration(to: .now) > .milliseconds(500) { lookAgain() } else { hover() }
            }
            view.onClick = { [weak self] in
                guard let self else { return }
                lookAgain()
                if let hovered { finish(.window(hovered, screen: screen)) }
            }
            view.onReturn = { [weak self] in self?.takeWindow() }
        }
    }

    // MARK: Keys

    private func keysLead() {
        // Anew with every key: nudges between them must not add up to a move.
        pointerRested = around.pointer()
        // Two crosshairs would be one too many.
        if around.isShown { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    /// Whether what macOS says of the pointer counts. After the keys it has to go some way first: a window that comes up under
    /// it also makes a move, and a nudge of the table must not undo what the keys have done.
    private func pointerLeads(_ deed: SelectionView.Deed, in view: SelectionView) -> Bool {
        let now = around.pointer()
        if let rested = pointerRested, deed == .moves || deed == .leaves {
            guard hypot(now.x - rested.x, now.y - rested.y) >= 4 else { return false }
        }
        // The screen it goes to may have spoken first.
        guard deed != .leaves else { return true }
        // An area with a corner stays on its screen, as one that is dragged does, and goes along at the edge. Only a new drag
        // puts it away.
        if deed != .drags, let home = areaElsewhere(view) {
            if deed == .moves {
                pointerRested = nil
                panels[home].view.follow(local(now, panels[home].screen))
            }
            return false
        }
        pointerRested = nil
        for (index, entry) in panels.enumerated() { if entry.view === view { current = index } else { entry.view.dropAim() } }
        return true
    }

    /// Another screen where a first corner has been set.
    private func areaElsewhere(_ view: SelectionView) -> Int? { panels.firstIndex { $0.view !== view && $0.view.aim?.corner != nil } }

    /// A click beside the screen with the area takes it, as a click on that screen does.
    private func takeAreaElsewhere(than view: SelectionView) {
        guard let home = areaElsewhere(view) else { return }
        giveKeys(to: home)
        panels[home].view.takeArea()
    }

    /// ⇥ and ⇧⇥: to the next screen, or to the next window.
    private func go(by step: Int) {
        switch mode {
        case .area:
            // From left to right, and from the top where one stands over the other.
            let order = panels.indices.sorted { (panels[$0].screen.frame.minX, -panels[$0].screen.frame.maxY) < (panels[$1].screen.frame.minX, -panels[$1].screen.frame.maxY) }
            guard let next = Round.next(after: order.firstIndex(of: current), by: step, of: order.count) else { return }
            keysLead()
            for (index, entry) in panels.enumerated() where index != order[next] { entry.view.pointerMoved(to: .zero, inside: false) }
            if order[next] != current {
                panels[current].view.dropAim()
                giveKeys(to: order[next])
            }
            panels[current].view.takeAim(says: order.count > 1 ? L.screenSpoken(next + 1, of: order.count) : nil)
        case .window:
            windows = around.windows()
            looked = .now
            guard let next = Round.next(after: windows.firstIndex { $0.id == hovered?.id }, by: step, of: windows.count) else { return Patience.say([L.noWindows]) }
            keysLead()
            hovered = windows[next]
            light()
            Patience.sayWhenStill([L.windowSpoken(windows[next].name, next + 1, of: windows.count)])
        }
    }

    /// ↩ takes the window that is lit; when none is, the one in front lights up first.
    private func takeWindow() {
        lookAgain()
        guard let hovered else { return go(by: 1) }
        finish(.window(hovered, screen: panels[mostOf(hovered)].screen))
    }

    /// The screen a window is on, or most of it.
    private func mostOf(_ window: ListedWindow) -> Int {
        func share(_ index: Int) -> CGFloat {
            let part = panels[index].screen.frame.intersection(window.frame)
            return part.isNull ? 0 : part.width * part.height
        }
        return panels.indices.max { share($0) < share($1) } ?? 0
    }

    private var hint: String {
        switch mode {
        case .area(let hint, _, _): hint
        case .window: L.hintWindow
        }
    }

    private var looked = ContinuousClock.now

    private func lookAgain() {
        windows = around.windows()
        looked = .now
        hover()
    }

    /// The window under the pointer; while the keys lead, the one they have gone to, for as long as it is there.
    private func hover() {
        let before = hovered
        hovered = pointerRested == nil ? windows.under(around.pointer()) : windows.first { $0.id == hovered?.id }
        light()
        if let hovered, hovered.id != before?.id { Patience.sayWhenStill([hovered.name]) }
    }

    private func light() {
        let keysLead = pointerRested != nil, home = hovered.map(mostOf)
        for (index, entry) in panels.enumerated() {
            let rect = hovered.map { entry.screen.local($0.frame) }
            if keysLead {
                // At the window's upper left corner, on the screen that has the most of it: the pointer is somewhere else.
                let part = rect?.intersection(entry.view.bounds)
                entry.view.highlight(rect, label: hovered.map { L.takes($0.name) } ?? L.hintWindow, at: index == home ? part.map { CGPoint(x: $0.minX, y: $0.maxY) } : nil)
            } else {
                let isHere = NSMouseInRect(around.pointer(), entry.screen.frame, false)
                entry.view.highlight(rect, label: hovered.map { "\($0.appName) · \(L.hintWindow)" } ?? hint, at: isHere ? local(around.pointer(), entry.screen) : nil)
            }
        }
    }

    func cancel() { finish(.cancelled) }

    /// For the measuring run: ends as if this rectangle had been dragged.
    func choose(_ rect: CGRect, on screen: NSScreen) -> Bool {
        guard let entry = panels.first(where: { $0.screen == screen }) else { return false }
        entry.view.showSelection(rect)
        entry.view.onSelect?(rect)
        return true
    }

    /// For the headless check: the view that gets the keys, and all of them.
    var keyView: SelectionView? { panels.indices.contains(current) ? panels[current].view : nil }
    var views: [SelectionView] { panels.map(\.view) }

    private func finish(_ outcome: Outcome) {
        guard let completion else { return }
        self.completion = nil
        Patience.hush()
        if around.isShown {
            HotKeys.shared.listenForEscape(nil)
            NSCursor.setHiddenUntilMouseMoves(false)
        }
        layout?.stop()
        layout = nil
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
        for entry in panels {
            entry.panel.orderOut(nil)
            entry.view.letGo()
            // Back to waiting, unless the screen has changed or another window took the place meanwhile.
            if around.isShown, entry.window.fits(entry.screen), Self.ready[entry.screen.displayID] == nil { Self.ready[entry.screen.displayID] = entry.window } else { entry.window.close() }
        }
        panels = []
        NSCursor.arrow.set()
        completion(outcome)
    }
}

/// One screen of the overlay. Everything is plain layers of one color, moved about: nothing is redrawn while dragging,
/// and there is no backing store the size of the screen.
final class SelectionView: NSView {
    var onSelect: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    var onMove: (() -> Void)?
    var onClick: (() -> Void)?
    /// ⇥ is 1, ⇧⇥ is -1.
    var onStep: ((Int) -> Void)?
    /// ↩ where a window is picked.
    var onReturn: (() -> Void)?
    /// The keys are being used.
    var onKeys: (() -> Void)?
    enum Deed { case moves, leaves, presses, drags }
    /// Whether what the pointer does counts here, or the keys lead, or an area on another screen; asked before anything comes
    /// of it.
    var pointerLeads: (Deed) -> Bool = { _ in true }
    /// A click while the area is on another screen.
    var onClickElsewhere: (() -> Void)?
    /// Where the pointer is, also when that is on another screen.
    var pointer: () -> CGPoint? = { nil }
    var selectsArea = true
    var clickTakesAll = false
    /// The area is for a video, which has even sides: it gets them here already, so that its edges are where they are shown.
    var isEven = false

    private var frozen: FrozenScreen?
    private var hint = ""
    private let scale: CGFloat
    private let picture = CALayer()
    /// Above, below, left and right of the selection.
    private let shades = (0..<4).map { _ in CALayer() }
    private let edge = CALayer()
    private let label = PointerLabel()
    let loupe: Loupe
    private var magnifies = true
    /// The keys' own crosshair: two bars, dark and wide under white and thin, to be seen on everything.
    private let cross = (0..<4).map { _ in CALayer() }
    /// Where a drag began.
    private var anchor: CGPoint?
    /// Where the keys are, once they are used.
    private(set) var aim: Aim?
    private(set) var hole: CGRect?

    convenience init(size: CGSize, scale: CGFloat, frozen: FrozenScreen?, hint: String, magnifies: Bool = true) {
        self.init(size: size, scale: scale)
        begin(frozen: frozen, hint: hint, magnifies: magnifies)
    }

    /// A view without a picture, waiting to be used.
    init(size: CGSize, scale: CGFloat) {
        self.scale = scale
        loupe = Loupe(scale: scale)
        super.init(frame: CGRect(origin: .zero, size: size))
        let root = CALayer()
        layer = root
        wantsLayer = true
        // Almost clear, so that a window pick still gets the clicks.
        root.backgroundColor = CGColor(gray: 0, alpha: 0.002)
        picture.contentsGravity = .resize
        picture.frame = bounds
        root.addSublayer(picture)
        shades.forEach { root.addSublayer($0) }
        edge.borderColor = CGColor(gray: 1, alpha: 0.95)
        edge.borderWidth = 1
        edge.isHidden = true
        root.addSublayer(edge)
        for (index, bar) in cross.enumerated() {
            bar.backgroundColor = index < 2 ? CGColor(gray: 0, alpha: 0.75) : CGColor(gray: 1, alpha: 1)
            root.addSublayer(bar)
        }
        label.contentsScale = scale
        root.addSublayer(label)
        root.addSublayer(loupe.plate)
        setHole(nil)
        setCross(nil)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { nil }

    /// A new selection, as if the view were new: nothing of the one before is left.
    func begin(frozen: FrozenScreen?, hint: String, magnifies: Bool = true) {
        self.frozen = frozen
        self.hint = hint
        self.magnifies = magnifies
        setAccessibilityLabel(hint)
        withoutAnimation {
            picture.contents = frozen?.surface
            loupe.picture = magnifies ? frozen?.surface : nil
            clear()
            setHole(nil)
            setCross(nil)
        }
    }

    /// Lets go of the frozen screen at once, and of everything that belonged to this selection.
    func letGo() {
        withoutAnimation {
            picture.contents = nil
            loupe.picture = nil
            clear()
            setHole(nil)
            setCross(nil)
        }
        setAccessibilityValue(nil)
        frozen = nil
        anchor = nil
        aim = nil
        staysOpen = false
        selectsArea = true
        clickTakesAll = false
        isEven = false
        before = nil
        onSelect = nil
        onCancel = nil
        onMove = nil
        onClick = nil
        onStep = nil
        onReturn = nil
        onKeys = nil
        onClickElsewhere = nil
        pointerLeads = { _ in true }
        pointer = { nil }
        cornerWaits = false
        ending = nil
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    private var cursor: NSCursor { selectsArea ? .crosshair : .pointingHand }

    // MARK: Pointer

    /// What goes with the pointer without a selection.
    func pointerMoved(to point: CGPoint, inside: Bool) {
        withoutAnimation { if inside { stand(at: Geometry.snapped(point, in: bounds.size, scale: scale), hint) } else { clear() } }
        if inside { cursor.set() }
    }

    /// Nothing beside the pointer.
    private func clear() {
        label.isHidden = true
        loupe.hide()
    }

    /// Words beside a place, and the magnifier between the two when it is wanted. They stand on one side of it together, never
    /// over it: where the screen ends they go to the other side.
    private func stand(at point: CGPoint, _ words: String, area: CGRect? = nil, edge: Aim.Edge? = nil, from corner: CGPoint? = nil) {
        label.isHidden = false
        guard magnifies, selectsArea, let frozen else {
            loupe.hide()
            return label.show(words, at: point, in: bounds)
        }
        let area = area.map { Geometry.pixelRect($0, viewSize: bounds.size, imageWidth: frozen.width, imageHeight: frozen.height) }.flatMap { $0.width + $0.height > 0 ? $0 : nil }
        let glass = Loupe.size(hasArea: area != nil, hasEdge: edge != nil), plate = PointerLabel.size(words), gap: CGFloat = 6
        let origin = Geometry.beside(point, size: CGSize(width: glass.width, height: glass.height + gap + plate.height), bounds: bounds, from: corner)
        // The magnifier next to the place, the words beyond it, where they are over or under the place and never on it. Long
        // ones may reach back past the magnifier.
        let isRight = origin.x > point.x, isAbove = origin.y > point.y
        loupe.show(LoupeView(at: point, viewSize: bounds.size, imageWidth: frozen.width, imageHeight: frozen.height), area: area, edge: edge,
                   at: CGPoint(x: origin.x, y: isAbove ? origin.y : origin.y + plate.height + gap))
        let left = min(max(isRight ? origin.x : origin.x + glass.width - plate.width, 4), max(4, bounds.width - 4 - plate.width))
        label.show(words, in: CGRect(origin: CGPoint(x: left, y: isAbove ? origin.y + glass.height + gap : origin.y), size: plate))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        guard pointerLeads(.moves) else { return }
        window?.makeKey()
        if aim?.corner != nil {
            cursor.set()
            follow(convert(event.locationInWindow, from: nil))
        } else if selectsArea {
            dropAim()
            pointerMoved(to: convert(event.locationInWindow, from: nil), inside: true)
        } else { cursor.set() }
        onMove?()
    }

    override func mouseExited(with event: NSEvent) {
        guard pointerLeads(.leaves) else { return }
        if anchor == nil, aim == nil { withoutAnimation { clear() } }
        onMove?()
    }

    /// A corner set with the keys stays, and the pointer takes the other one: an area without holding a button down.
    func follow(_ point: CGPoint) {
        // One that a drag has left open is the keys' alone.
        guard !staysOpen else { return }
        aim?.go(to: point)
        showAim()
    }

    /// The button went up with ⇧ held: the area waits for its last touches, and the pointer leaves it alone.
    private(set) var staysOpen = false

    private func leaveOpen(from corner: CGPoint, to point: CGPoint) {
        onKeys?()
        aim = Aim(from: corner, to: point, in: bounds.size, scale: scale, isEven: isEven)
        staysOpen = true
        showAim()
        Patience.say([spoken, L.staysOpen])
    }

    /// The button is down and an area with a corner is there: a click takes it, a drag begins a new one.
    private var cornerWaits = false
    /// That area, while the new drag may still come to nothing.
    private var before: (aim: Aim, staysOpen: Bool)?

    override func mouseDown(with event: NSEvent) {
        let isElsewhere = !pointerLeads(.presses)
        guard selectsArea else { return onClick?() ?? () }
        cornerWaits = isElsewhere || aim?.corner != nil
        if !cornerWaits { dropAim() }
        anchor = snapped(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = end(event, from: anchor), rect = Geometry.rect(from: anchor, to: point)
        if cornerWaits {
            // Well over what a hand slips while it clicks: the area may have been adjusted pixel by pixel.
            guard max(rect.width, rect.height) >= 12 else { return }
            cornerWaits = false
            before = aim.map { ($0, staysOpen) }
            _ = pointerLeads(.drags)
            dropAim()
        }
        cursor.set()
        withoutAnimation {
            setHole(rect)
            stand(at: point, magnifies && frozen != nil ? L.releaseToAdjust : size(rect), area: rect, from: anchor)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let anchor else { return }
        self.anchor = nil
        if cornerWaits {
            cornerWaits = false
            return aim == nil ? onClickElsewhere?() ?? () : takeArea()
        }
        let point = end(event, from: anchor), rect = Geometry.rect(from: anchor, to: point), before = before
        self.before = nil
        // A click without a drag chooses nothing, unless it was offered; the overlay waits for a real one.
        guard isEnough(rect) else {
            if let before {
                (aim, staysOpen) = before
                return showAim()
            }
            if clickTakesAll { return onSelect?(bounds) ?? () }
            withoutAnimation { setHole(nil) }
            pointerMoved(to: convert(event.locationInWindow, from: nil), inside: true)
            return
        }
        if event.modifierFlags.contains(.shift) { leaveOpen(from: anchor, to: point) } else { onSelect?(rect) }
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    /// On the display's own pixel grid and inside the screen.
    private func snapped(_ event: NSEvent) -> CGPoint { Geometry.snapped(convert(event.locationInWindow, from: nil), in: bounds.size, scale: scale) }

    /// Where a drag from `corner` ends.
    private func end(_ event: NSEvent, from corner: CGPoint) -> CGPoint { isEven ? Geometry.evened(snapped(event), from: corner, scale: scale) : snapped(event) }

    /// Less than this is a click, or a corner that hasn't gone anywhere yet.
    private func isEnough(_ rect: CGRect) -> Bool { rect.width >= 3 && rect.height >= 3 }

    /// The size a selection will have as a picture.
    private func pixels(_ rect: CGRect) -> (width: Int, height: Int) {
        let pixels = Geometry.pixelRect(rect, viewSize: bounds.size, imageWidth: frozen?.width ?? Int(bounds.width * scale), imageHeight: frozen?.height ?? Int(bounds.height * scale))
        return (Int(pixels.width), Int(pixels.height))
    }

    private func size(_ rect: CGRect) -> String {
        let pixels = pixels(rect)
        return L.pixels(pixels.width, pixels.height)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // With ⌘ or ⌃ a key is somebody else's, and in the middle of a drag the hand on the mouse decides.
        guard flags.isDisjoint(with: [.command, .control]), anchor == nil else { return }
        let far = flags.contains(.option) ? 100 : flags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: onCancel?()
        case 48: onStep?(flags.contains(.shift) ? -1 : 1)
        case 123: moveAim(-far, 0)
        case 124: moveAim(far, 0)
        case 125: moveAim(0, -far)
        case 126: moveAim(0, far)
        // Held down, the key that opened the selection from the menu must not end it.
        case 49 where selectsArea && !event.isARepeat: setCorner()
        case 36 where !event.isARepeat, 49 where !event.isARepeat, 76 where !event.isARepeat: ending = event.keyCode
        default: break
        }
    }

    /// The key that ends the selection when it comes up. Ending it as the key goes down would leave the rest to the app in front:
    /// held a moment too long, ↩ would send a message there.
    private var ending: UInt16?

    override func keyUp(with event: NSEvent) {
        guard event.keyCode == ending, anchor == nil else { return }
        ending = nil
        if selectsArea { takeArea() } else { onReturn?() }
    }

    private func moveAim(_ right: Int, _ up: Int) {
        // Windows stand in a row: right and down are on, left and up are back.
        guard selectsArea else { return onStep?(right > 0 || up < 0 ? 1 : -1) ?? () }
        beginAim()
        aim?.move(right: right, up: up)
        showAim()
        Patience.sayWhenStill([spoken])
    }

    private func setCorner() {
        beginAim()
        let isFirst = aim?.corner == nil
        aim?.setCorner()
        showAim()
        Patience.say([isFirst ? L.firstCorner : L.otherCorner])
    }

    func takeArea() {
        guard let aim, let corner = aim.corner else {
            if clickTakesAll { return onSelect?(bounds) ?? () }
            // Shows the crosshair, with what to press beside it.
            beginAim()
            showAim()
            return Patience.say([L.noArea])
        }
        let rect = Geometry.rect(from: corner, to: aim.point)
        if isEnough(rect) { onSelect?(rect) } else { Patience.say([L.firstCorner]) }
    }

    /// The keys begin where the pointer is, or in the middle when it is on another screen.
    private func beginAim() {
        onKeys?()
        guard aim == nil else { return }
        // Pushed to the top, the pointer stands on the upper edge itself, which `CGRect.contains` leaves out.
        aim = Aim(at: pointer().flatMap { NSMouseInRect($0, bounds, false) ? $0 : nil } ?? CGPoint(x: bounds.midX, y: bounds.midY), in: bounds.size, scale: scale, isEven: isEven)
    }

    /// The keys have come from another screen.
    func takeAim(says words: String?) {
        beginAim()
        showAim()
        Patience.say([words, spoken])
    }

    /// The pointer leads again, or the keys have gone to another screen.
    func dropAim() {
        guard aim != nil else { return }
        aim = nil
        staysOpen = false
        setAccessibilityValue(nil)
        withoutAnimation {
            setHole(nil)
            setCross(nil)
            clear()
        }
    }

    /// The crosshair's place, or the size of the area.
    private var spoken: String? {
        guard let aim else { return nil }
        if let rect = aim.rect {
            let pixels = pixels(rect), size = L.pixelsSpoken(pixels.width, pixels.height)
            return aim.edge.map { "\(L.edge($0)). \(size)" } ?? size
        }
        return L.placeSpoken(Int((aim.point.x * scale).rounded()), Int(((bounds.height - aim.point.y) * scale).rounded()))
    }

    private func showAim() {
        guard let aim else { return }
        let words: String, hasGlass = magnifies && frozen != nil
        if let rect = aim.rect {
            // The magnifier has the size under it already.
            words = isEnough(rect) ? (hasGlass ? L.adjust : L.takes(size(rect))) : hasGlass || pixels(rect) == (0, 0) ? L.grow : size(rect)
        } else { words = L.aim(orAll: clickTakesAll) }
        setAccessibilityValue(spoken)
        withoutAnimation {
            setHole(aim.rect.flatMap { $0.isEmpty ? nil : $0 })
            setCross(aim.point, isWhole: aim.corner == nil)
            stand(at: aim.point, words, area: aim.rect, edge: aim.edge, from: aim.corner)
        }
    }

    /// From edge to edge, to be found at once and to line the first corner up with something far away; at a corner that moves,
    /// a small one that leaves the area to be seen.
    private func setCross(_ point: CGPoint?, isWhole: Bool = true) {
        cross.forEach { $0.isHidden = point == nil }
        guard let point else { return }
        let arm: CGFloat = 11
        for (index, bar) in cross.enumerated() {
            let half: CGFloat = index < 2 ? 1.5 : 0.5, reach = isWhole ? nil : arm + half - 0.5
            bar.frame = index % 2 == 0
                ? CGRect(x: reach.map { point.x - $0 } ?? bounds.minX, y: point.y - half, width: reach.map { 2 * $0 } ?? bounds.width, height: 2 * half)
                : CGRect(x: point.x - half, y: reach.map { point.y - $0 } ?? bounds.minY, width: 2 * half, height: reach.map { 2 * $0 } ?? bounds.height)
        }
    }

    /// For the drawn previews and the checks: whether the keys' crosshair is there, and what stands beside it.
    var showsCross: Bool { !cross[0].isHidden }
    var words: String? { label.isHidden ? nil : label.words }
    var wordsFrame: CGRect { label.frame }

    // MARK: Layers

    /// Lights up a window, with a word at a place where there is one for it.
    func highlight(_ rect: CGRect?, label text: String, at place: CGPoint?) {
        withoutAnimation {
            setHole(rect.map { $0.intersection(bounds) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 })
            label.isHidden = place == nil
            if let place { label.show(text, at: place, in: bounds) }
        }
        setAccessibilityValue(rect == nil ? nil : text)
    }

    /// For the drawn previews.
    var pictureForPreview: CGImage? { frozen?.image }

    /// For the drawn previews and the measuring run: a selection as if dragged, to its lower right corner or to another one.
    func showSelection(_ rect: CGRect, to end: CGPoint? = nil) {
        let end = end ?? CGPoint(x: rect.maxX, y: rect.minY)
        withoutAnimation {
            setHole(rect)
            stand(at: end, magnifies && frozen != nil ? L.releaseToAdjust : size(rect), area: rect, from: CGPoint(x: rect.minX + rect.maxX - end.x, y: rect.minY + rect.maxY - end.y))
        }
    }

    private func setHole(_ rect: CGRect?) {
        hole = rect
        let shade = CGColor(gray: 0, alpha: rect == nil ? 0.22 : 0.45)
        shades.forEach { $0.backgroundColor = shade }
        guard let rect else {
            shades[0].frame = bounds
            for shade in shades.dropFirst() { shade.frame = .zero }
            edge.isHidden = true
            return
        }
        shades[0].frame = CGRect(x: 0, y: rect.maxY, width: bounds.width, height: max(0, bounds.height - rect.maxY))
        shades[1].frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, rect.minY))
        shades[2].frame = CGRect(x: 0, y: rect.minY, width: max(0, rect.minX), height: rect.height)
        shades[3].frame = CGRect(x: rect.maxX, y: rect.minY, width: max(0, bounds.width - rect.maxX), height: rect.height)
        edge.isHidden = false
        // Just outside the selection, so the edge never hides a pixel that will be captured.
        edge.frame = rect.insetBy(dx: -1, dy: -1)
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// White text on a dark rounded plate beside the pointer.
final class PointerLabel: CALayer {
    private let text = CATextLayer()
    /// Layers aren't tied to the main thread, but this font is only read.
    nonisolated(unsafe) private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

    override init() {
        super.init()
        backgroundColor = CGColor(gray: 0.08, alpha: 0.88)
        cornerRadius = 6
        text.font = Self.font
        text.fontSize = Self.font.pointSize
        text.foregroundColor = CGColor(gray: 1, alpha: 1)
        text.alignmentMode = .center
        addSublayer(text)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    override var contentsScale: CGFloat {
        didSet { text.contentsScale = contentsScale }
    }

    var words: String? { text.string as? String }

    static func size(_ string: String) -> CGSize { CGSize(width: ceil((string as NSString).size(withAttributes: [.font: font]).width) + 16, height: 24) }

    func show(_ string: String, at pointer: CGPoint, in bounds: CGRect) {
        let size = Self.size(string)
        show(string, in: CGRect(origin: Geometry.labelOrigin(pointer: pointer, size: size, bounds: bounds), size: size))
    }

    func show(_ string: String, in plate: CGRect) {
        frame = plate
        if words != string { text.string = string }
        let height = ceil((string as NSString).size(withAttributes: [.font: Self.font]).height)
        text.frame = CGRect(x: 0, y: (plate.height - height) / 2, width: plate.width, height: height)
    }
}
