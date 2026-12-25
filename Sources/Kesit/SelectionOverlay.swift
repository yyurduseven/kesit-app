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
@MainActor
final class SelectionOverlay {
    enum Mode {
        /// `clickTakesAll`: a click without a drag chooses the whole screen.
        case area(hint: String, clickTakesAll: Bool = false)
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

    init(mode: Mode, completion: @escaping (Outcome) -> Void) {
        self.mode = mode
        self.completion = completion
        if case .window = mode { windows = ListedWindow.onScreen() }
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
        if let waiting = Self.ready.removeValue(forKey: screen.displayID), waiting.fits(screen) {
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
        let pointerIsHere = NSMouseInRect(NSEvent.mouseLocation, screen.frame, false)
        if pointerIsHere || panels.isEmpty { panel.makeKey() }
        panels.append((screen, panel, view, window))
        view.pointerMoved(to: panel.mouseLocationOutsideOfEventStream, inside: pointerIsHere)
        if case .window = mode { hover() }
        step(.window)
        CATransaction.flush()
        step(.show)
    }

    /// Everything a window needs for this selection, before it shows.
    private func fill(_ window: Ready, _ screen: NSScreen, _ frozen: FrozenScreen?) {
        let view = window.view
        view.begin(frozen: frozen, hint: hint)
        view.onCancel = { [weak self] in self?.cancel() }
        switch mode {
        case let .area(_, clickTakesAll):
            view.clickTakesAll = clickTakesAll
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
        }
    }

    private var hint: String {
        switch mode {
        case .area(let hint, _): hint
        case .window: L.hintWindow
        }
    }

    private var looked = ContinuousClock.now

    private func lookAgain() {
        windows = ListedWindow.onScreen()
        looked = .now
        hover()
    }

    private func hover() {
        hovered = windows.under(NSEvent.mouseLocation)
        for entry in panels {
            entry.view.highlight(hovered.map { entry.screen.local($0.frame) }, label: hovered.map { "\($0.appName) · \(L.hintWindow)" })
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

    private func finish(_ outcome: Outcome) {
        guard let completion else { return }
        self.completion = nil
        HotKeys.shared.listenForEscape(nil)
        layout?.stop()
        layout = nil
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
        for entry in panels {
            entry.panel.orderOut(nil)
            entry.view.letGo()
            // Back to waiting, unless the screen has changed or another window took the place meanwhile.
            if entry.window.fits(entry.screen), Self.ready[entry.screen.displayID] == nil { Self.ready[entry.screen.displayID] = entry.window } else { entry.window.close() }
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
    var selectsArea = true
    var clickTakesAll = false

    private var frozen: FrozenScreen?
    private var hint = ""
    private let scale: CGFloat
    private let picture = CALayer()
    /// Above, below, left and right of the selection.
    private let shades = (0..<4).map { _ in CALayer() }
    private let edge = CALayer()
    private let label = PointerLabel()
    private var anchor: CGPoint?
    private var hole: CGRect?

    convenience init(size: CGSize, scale: CGFloat, frozen: FrozenScreen?, hint: String) {
        self.init(size: size, scale: scale)
        begin(frozen: frozen, hint: hint)
    }

    /// A view without a picture, waiting to be used.
    init(size: CGSize, scale: CGFloat) {
        self.scale = scale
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
        label.contentsScale = scale
        root.addSublayer(label)
        setHole(nil)
    }

    required init?(coder: NSCoder) { nil }

    /// A new selection, as if the view were new: nothing of the one before is left.
    func begin(frozen: FrozenScreen?, hint: String) {
        self.frozen = frozen
        self.hint = hint
        withoutAnimation {
            picture.contents = frozen?.surface
            label.isHidden = true
            setHole(nil)
        }
    }

    /// Lets go of the frozen screen at once, and of everything that belonged to this selection.
    func letGo() {
        withoutAnimation {
            picture.contents = nil
            label.isHidden = true
            setHole(nil)
        }
        frozen = nil
        anchor = nil
        selectsArea = true
        clickTakesAll = false
        onSelect = nil
        onCancel = nil
        onMove = nil
        onClick = nil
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

    /// The label's place and text without a selection.
    func pointerMoved(to point: CGPoint, inside: Bool) {
        withoutAnimation {
            label.isHidden = !inside
            if inside { label.show(hint, at: point, in: bounds) }
        }
        if inside { cursor.set() }
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        window?.makeKey()
        if selectsArea { pointerMoved(to: convert(event.locationInWindow, from: nil), inside: true) } else { cursor.set() }
        onMove?()
    }

    override func mouseExited(with event: NSEvent) {
        if anchor == nil { withoutAnimation { label.isHidden = true } }
        onMove?()
    }

    override func mouseDown(with event: NSEvent) {
        if selectsArea { anchor = snapped(event) } else { onClick?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = snapped(event), rect = Geometry.rect(from: anchor, to: point)
        cursor.set()
        withoutAnimation {
            setHole(rect)
            let pixels = Geometry.pixelRect(rect, viewSize: bounds.size, imageWidth: frozen?.width ?? Int(bounds.width * scale),
                                            imageHeight: frozen?.height ?? Int(bounds.height * scale))
            label.isHidden = false
            label.show(L.pixels(Int(pixels.width), Int(pixels.height)), at: point, in: bounds)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let anchor else { return }
        self.anchor = nil
        let rect = Geometry.rect(from: anchor, to: snapped(event))
        // A click without a drag chooses nothing, unless it was offered; the overlay waits for a real one.
        guard rect.width >= 3, rect.height >= 3 else {
            if clickTakesAll { return onSelect?(bounds) ?? () }
            withoutAnimation { setHole(nil) }
            pointerMoved(to: convert(event.locationInWindow, from: nil), inside: true)
            return
        }
        onSelect?(rect)
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() }
    }

    /// On the display's own pixel grid and inside the screen.
    private func snapped(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max((point.x * scale).rounded() / scale, 0), bounds.width),
                       y: min(max((point.y * scale).rounded() / scale, 0), bounds.height))
    }

    // MARK: Layers

    /// Lights up a window.
    func highlight(_ rect: CGRect?, label text: String?) {
        withoutAnimation {
            setHole(rect.map { $0.intersection(bounds) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 })
            guard let window, NSMouseInRect(window.mouseLocationOutsideOfEventStream, bounds, false) else {
                label.isHidden = true
                return
            }
            label.isHidden = false
            label.show(text ?? hint, at: window.mouseLocationOutsideOfEventStream, in: bounds)
        }
    }

    /// For the drawn previews.
    var pictureForPreview: CGImage? { frozen?.image }

    /// For the drawn previews: a selection as if dragged.
    func showSelection(_ rect: CGRect) {
        withoutAnimation {
            setHole(rect)
            let pixels = Geometry.pixelRect(rect, viewSize: bounds.size, imageWidth: frozen?.width ?? 0, imageHeight: frozen?.height ?? 0)
            label.isHidden = false
            label.show(L.pixels(Int(pixels.width), Int(pixels.height)), at: CGPoint(x: rect.maxX, y: rect.minY), in: bounds)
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

    func show(_ string: String, at pointer: CGPoint, in bounds: CGRect) {
        let size = (string as NSString).size(withAttributes: [.font: Self.font])
        let plate = CGSize(width: ceil(size.width) + 16, height: 24)
        frame = CGRect(origin: Geometry.labelOrigin(pointer: pointer, size: plate, bounds: bounds), size: plate)
        text.string = string
        text.frame = CGRect(x: 0, y: (plate.height - ceil(size.height)) / 2, width: plate.width, height: ceil(size.height))
    }
}
