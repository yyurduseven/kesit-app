import AppKit
import KesitLook
import KesitWords

/// The film from left to right: the recording with its two trimming handles, the clicks on it, and the zooms below. What can
/// be moved here with the pointer can be moved with the keys and with VoiceOver as well (TimelineParts.swift).
@MainActor
final class TimelineView: NSView {
    private let model: FilmModel
    /// What it lies on, which EditorView fills, and its quiet writing: the ruler, and the hint while there is no zoom.
    static let ground = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.11, alpha: 1), quiet = NSColor(white: 1, alpha: 0.75)
    private static let lane = NSColor(white: 1, alpha: 0.05)
    /// The size of small text on the Mac, 11 points.
    private static let small = NSFont.preferredFont(forTextStyle: .subheadline).pointSize
    private let side: CGFloat = 18, ruler: CGFloat = 20, bar: CGFloat = 46, lane: CGFloat = 30, gap: CGFloat = 8
    static let height: CGFloat = 20 + 46 + 8 + 30 + 14

    private enum Grip { case playhead, trimStart, trimEnd, zoom(Zoom, from: Double), zoomStart(Zoom), zoomEnd(Zoom) }
    private var grip: Grip?

    init(model: FilmModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(T.timeline)
        setAccessibilityHelp(T.keysHelpSpoken)
        observe()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    /// Draws again whenever something it shows has changed.
    private func observe() {
        withObservationTracking {
            _ = (model.edit, model.time, model.selected, model.strip.count, model.chosen, model.showsChosen)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.needsDisplay = true
                self?.tellAccessibility()
                self?.observe()
            }
        }
    }

    // MARK: Places

    private var room: CGFloat { max(1, bounds.width - 2 * side) }
    private func x(_ time: Double) -> CGFloat { side + room * time / model.duration }
    private func time(_ x: CGFloat) -> Double { max(0, min(model.duration, (x - side) / room * model.duration)) }
    private var barFrame: CGRect { CGRect(x: side, y: ruler, width: room, height: bar) }
    private func frame(_ zoom: Zoom) -> CGRect { CGRect(x: x(zoom.start), y: ruler + bar + gap, width: max(6, x(zoom.end) - x(zoom.start)), height: lane) }

    /// Where a part is seen; the ends of a zoom and of the film are their handles.
    func frame(of part: TimelinePart) -> CGRect {
        let whole = part.zoomID.flatMap { id in model.edit.zooms.first { $0.id == id } }.map(frame) ?? .zero, edge = min(10, whole.width / 3)
        return switch part {
        case .playhead: CGRect(x: x(model.time) - 6, y: 3, width: 12, height: ruler + bar + gap + lane - 1)
        case .trimStart: CGRect(x: x(model.kept.lowerBound), y: ruler, width: 9, height: bar)
        case .trimEnd: CGRect(x: x(model.kept.upperBound) - 9, y: ruler, width: 9, height: bar)
        case .zoom: whole
        case .zoomStart: CGRect(x: whole.minX, y: whole.minY, width: edge, height: whole.height)
        case .zoomEnd: CGRect(x: whole.maxX - edge, y: whole.minY, width: edge, height: whole.height)
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        drawRuler()
        // The recording.
        let whole = barFrame
        context.saveGState()
        NSBezierPath(roundedRect: whole, xRadius: 7, yRadius: 7).addClip()
        NSColor(white: 0.2, alpha: 1).setFill()
        whole.fill()
        let count = model.strip.count
        for (index, picture) in model.strip.enumerated() {
            let cell = CGRect(x: whole.minX + whole.width * CGFloat(index) / CGFloat(count), y: whole.minY, width: whole.width / CGFloat(count) + 1, height: whole.height)
            context.saveGState()
            context.clip(to: cell)
            let factor = max(cell.width / CGFloat(picture.width), cell.height / CGFloat(picture.height))
            let size = CGSize(width: CGFloat(picture.width) * factor, height: CGFloat(picture.height) * factor)
            context.translateBy(x: cell.midX - size.width / 2, y: cell.midY + size.height / 2)
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: CGRect(origin: .zero, size: size))
            context.restoreGState()
        }
        let kept = model.kept, cut = NSColor(white: 0.08, alpha: 0.78)
        cut.setFill()
        CGRect(x: whole.minX, y: whole.minY, width: x(kept.lowerBound) - whole.minX, height: whole.height).fill(using: .sourceOver)
        CGRect(x: x(kept.upperBound), y: whole.minY, width: whole.maxX - x(kept.upperBound), height: whole.height).fill(using: .sourceOver)
        context.restoreGState()
        // Its handles.
        let yellow = NSColor.systemYellow, keptFrame = CGRect(x: x(kept.lowerBound), y: whole.minY, width: x(kept.upperBound) - x(kept.lowerBound), height: whole.height)
        yellow.setStroke()
        let line = NSBezierPath(roundedRect: keptFrame.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        line.lineWidth = 2
        line.stroke()
        yellow.setFill()
        for edge in [CGRect(x: keptFrame.minX, y: whole.minY, width: 9, height: whole.height), CGRect(x: keptFrame.maxX - 9, y: whole.minY, width: 9, height: whole.height)] {
            NSBezierPath(roundedRect: edge, xRadius: 4, yRadius: 4).fill()
            NSColor(white: 0, alpha: 0.55).setFill()
            NSBezierPath(roundedRect: CGRect(x: edge.midX - 1, y: edge.midY - 7, width: 2, height: 14), xRadius: 1, yRadius: 1).fill()
            yellow.setFill()
        }
        // Clicks.
        for click in model.track.clicks where click.isInside {
            let dot = CGRect(x: x(click.time) - 3.5, y: whole.maxY - 11, width: 7, height: 7)
            NSColor(white: 0, alpha: 0.5).setFill()
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
        // Zooms.
        Self.lane.setFill()
        NSBezierPath(roundedRect: CGRect(x: side, y: ruler + bar + gap, width: room, height: lane), xRadius: 7, yRadius: 7).fill()
        for zoom in model.edit.zooms { draw(zoom) }
        if model.edit.zooms.isEmpty { text(T.addZoomHere, Self.quiet, at: CGPoint(x: side + 12, y: ruler + bar + gap + 8)) }
        // The playhead.
        let place = x(model.time)
        NSColor.white.setFill()
        CGRect(x: place - 0.75, y: 6, width: 1.5, height: ruler + bar + gap + lane - 4).fill()
        NSBezierPath(roundedRect: CGRect(x: place - 5, y: 4, width: 10, height: 12), xRadius: 4, yRadius: 4).fill()
        if model.showsChosen { mark(frame(of: model.chosen)) }
    }

    /// Around the part the arrow keys move: white with black on both sides, to be seen on every color here.
    private func mark(_ frame: CGRect) {
        let ring = NSBezierPath(roundedRect: frame.insetBy(dx: -2.5, dy: -2.5), xRadius: 6, yRadius: 6)
        NSColor.black.setStroke()
        ring.lineWidth = 5
        ring.stroke()
        NSColor.white.setStroke()
        ring.lineWidth = 2.5
        ring.stroke()
    }

    /// How a zoom is filled, as it is seen on its lane: in the Mac's own color, a little darker if white is read on it then.
    static func fill(isSelected: Bool, accent: NSColor = .controlAccentColor) -> NSColor {
        guard isSelected else { return Contrast.over(accent.withAlphaComponent(0.55), Contrast.over(lane, ground)) }
        let darker = Contrast.over(NSColor.black.withAlphaComponent(0.15), accent)
        return Contrast.ratio(.white, darker) >= Contrast.text ? darker : accent
    }

    private func draw(_ zoom: Zoom) {
        let frame = frame(zoom), isSelected = zoom.id == model.selected, fill = Self.fill(isSelected: isSelected), ink = Contrast.ink(on: fill)
        let shape = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        fill.setFill()
        shape.fill()
        if isSelected {
            NSColor.white.setStroke()
            shape.lineWidth = 1.5
            shape.stroke()
        }
        ink.withAlphaComponent(0.8).setFill()
        for edge in [frame.minX + 4, frame.maxX - 6] where frame.width > 24 { NSBezierPath(roundedRect: CGRect(x: edge, y: frame.midY - 6, width: 2, height: 12), xRadius: 1, yRadius: 1).fill() }
        let title = Words.decimal(zoom.scale) + "×"
        if frame.width > 46 { text(title, ink, at: CGPoint(x: frame.minX + 12, y: frame.midY - 7)) }
    }

    private func drawRuler() {
        // A mark every so many seconds that they stay readable.
        let steps = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300], step = steps.first { room * $0 / model.duration > 56 } ?? 600
        for time in stride(from: 0, through: model.duration, by: step) {
            NSColor(white: 1, alpha: 0.3).setFill()
            CGRect(x: x(time), y: ruler - 6, width: 1, height: 4).fill()
            let words = Self.clock(time, tenths: step < 1)
            guard x(time) + 3 + (words as NSString).size(withAttributes: [.font: Self.font]).width < bounds.width else { continue }
            text(words, Self.quiet, at: CGPoint(x: x(time) + 3, y: 1))
        }
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: small, weight: .medium)

    private func text(_ string: String, _ color: NSColor, at point: CGPoint) {
        (string as NSString).draw(at: point, withAttributes: [.font: Self.font, .foregroundColor: color])
    }

    static func clock(_ time: Double, tenths: Bool) -> String {
        // Tenths first: 120 steps of a sixtieth are 1.9999999999999978, which would read "0:01,10".
        let count = Int(time * 10 + 0.001), whole = count / 10
        return String(format: "%d:%02d", whole / 60, whole % 60) + (tenths ? "\(Words.locale.decimalSeparator ?? ".")\(count % 10)" : "")
    }

    // MARK: Keys

    /// Tab reaches it, and the window gives it the keys to begin with. What they do is in EditorKeys.
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, window.firstResponder === window { window.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        // Reached with Tab, it shows where the keys are.
        if NSApp?.currentEvent?.type == .keyDown { model.showsChosen = true }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        model.showsChosen = false
        return super.resignFirstResponder()
    }

    // MARK: VoiceOver

    /// One for each part, kept as long as the part is there, so that VoiceOver stays on it while it moves.
    private var elements: [TimelinePart: PartElement] = [:]

    private func element(for part: TimelinePart) -> PartElement {
        if let element = elements[part] { return element }
        let element = PartElement(part, model, self)
        elements[part] = element
        return element
    }

    override func accessibilityChildren() -> [Any]? {
        let parts = model.parts
        elements = elements.filter { parts.contains($0.key) }
        return parts.map(element)
    }

    override var accessibilityFocusedUIElement: Any? {
        // As in PartElement: asked on the main thread, which the compiler can't know.
        nonisolated(unsafe) var focused: Any = self
        MainActor.assumeIsolated { if model.showsChosen { focused = element(for: model.chosen) } }
        return focused
    }

    private var told: (parts: [TimelinePart], chosen: TimelinePart, moment: Double)?

    /// What has changed, told only once somebody has asked for the parts.
    private func tellAccessibility() {
        guard !elements.isEmpty else { return }
        let now = (parts: model.parts, chosen: model.chosen, moment: model.moment(of: model.chosen)), before = told
        told = now
        if before?.parts != now.parts { NSAccessibility.post(element: self, notification: .layoutChanged) }
        guard model.showsChosen else { return }
        if before?.chosen != now.chosen { NSAccessibility.post(element: element(for: now.chosen), notification: .focusedUIElementChanged) }
        else if before?.moment != now.moment, !model.isPlaying { NSAccessibility.post(element: element(for: now.chosen), notification: .valueChanged) }
    }

    // MARK: Pointer

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func grip(at point: CGPoint) -> Grip {
        let kept = model.kept
        if barFrame.insetBy(dx: -10, dy: 0).contains(point) {
            let first = abs(point.x - x(kept.lowerBound) - 4), last = abs(point.x - x(kept.upperBound) + 4)
            if min(first, last) < 10 { return first < last ? .trimStart : .trimEnd }
        }
        // The chosen one first, should two touch.
        for zoom in model.edit.zooms.sorted(by: { a, _ in a.id == model.selected }) {
            let frame = frame(zoom)
            guard frame.insetBy(dx: -4, dy: 0).contains(point) else { continue }
            let edge = min(9, frame.width / 4)
            if point.x < frame.minX + edge { return .zoomStart(zoom) }
            if point.x > frame.maxX - edge { return .zoomEnd(zoom) }
            return .zoom(zoom, from: time(point.x))
        }
        return .playhead
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // With the pointer a zoom is only selected: the arrows go on stepping through the pictures.
        (model.chosen, model.showsChosen) = (.playhead, false)
        model.beginDrag()
        let point = convert(event.locationInWindow, from: nil), taken = grip(at: point)
        grip = taken
        switch taken {
        case let .zoom(zoom, _), let .zoomStart(zoom), let .zoomEnd(zoom):
            model.pause()
            model.selected = zoom.id
            model.showSelected()
        case .playhead:
            if event.clickCount == 2, point.y > ruler + bar { return model.addZoom(at: time(point.x)) }
            model.selected = nil
            model.pause()
            model.seek(to: time(point.x))
        case .trimStart, .trimEnd: model.pause()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let now = time(convert(event.locationInWindow, from: nil).x), duration = model.duration
        switch grip {
        case .playhead: model.seek(to: now)
        case .trimStart: model.trim(start: now)
        case .trimEnd: model.trim(end: now)
        case let .zoom(zoom, from): model.change("tasi \(zoom.id)") { $0.zooms.place(zoom.id, start: zoom.start + now - from, end: zoom.end + now - from, duration: duration) }
        case let .zoomStart(zoom): model.change("uc \(zoom.id)") { $0.zooms.place(zoom.id, start: now, end: zoom.end, duration: duration) }
        case let .zoomEnd(zoom): model.change("uc \(zoom.id)") { $0.zooms.place(zoom.id, start: zoom.start, end: now, duration: duration) }
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        grip = nil
        model.endDrag()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .cursorUpdate], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        switch grip(at: convert(event.locationInWindow, from: nil)) {
        case .trimStart, .trimEnd, .zoomStart, .zoomEnd: NSCursor.resizeLeftRight.set()
        case .zoom: NSCursor.openHand.set()
        case .playhead: NSCursor.arrow.set()
        }
    }
}

/// A part of the timeline as VoiceOver meets it: a slider that says where it is in seconds and moves a tenth of one at a time.
/// AppKit doesn't promise the compiler that it asks on the main thread; it does, and `now` says so.
final class PartElement: NSAccessibilityElement {
    /// What it speaks for.
    @MainActor
    private final class Held {
        let part: TimelinePart, model: FilmModel
        weak var view: TimelineView?
        init(_ part: TimelinePart, _ model: FilmModel, _ view: TimelineView) { (self.part, self.model, self.view) = (part, model, view) }

        /// The playhead by a tenth as well: a sixtieth, one picture, would take sixty presses for a second. False at the end
        /// of its way.
        func step(_ seconds: Double) -> Bool {
            let before = model.moment(of: part)
            model.move(part, to: before + seconds)
            return model.moment(of: part) != before
        }
    }

    private let held: Held

    @MainActor
    init(_ part: TimelinePart, _ model: FilmModel, _ view: TimelineView) {
        held = Held(part, model, view)
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityParent(view)
    }

    private func now<Answer: Sendable>(_ answer: @MainActor (Held) -> Answer) -> Answer {
        let held = held
        return MainActor.assumeIsolated { answer(held) }
    }

    override func accessibilityLabel() -> String? { now { $0.model.name(of: $0.part) } }
    override func accessibilityValue() -> Any? { NSNumber(value: now { $0.model.moment(of: $0.part) }) }
    override func accessibilityValueDescription() -> String? { now { $0.model.spoken($0.part) } }
    override func accessibilityMinValue() -> Any? { NSNumber(value: now { $0.model.reach(of: $0.part).lowerBound }) }
    override func accessibilityMaxValue() -> Any? { NSNumber(value: now { $0.model.reach(of: $0.part).upperBound }) }
    override func accessibilityOrientation() -> NSAccessibilityOrientation { .horizontal }
    override func accessibilityFrame() -> NSRect {
        now { held in held.view.map { NSAccessibility.screenRect(fromView: $0, rect: $0.frame(of: held.part)) } ?? .zero }
    }

    override func isAccessibilityFocused() -> Bool { now { $0.model.showsChosen && $0.model.chosen == $0.part } }
    override func setAccessibilityFocused(_ isFocused: Bool) {
        guard isFocused else { return }
        now { held in
            if let view = held.view { view.window?.makeFirstResponder(view) }
            held.model.showsChosen = true
            held.model.choose(held.part)
        }
    }

    override func setAccessibilityValue(_ value: Any?) {
        guard let moment = (value as? NSNumber)?.doubleValue else { return }
        now { $0.model.move($0.part, to: moment) }
    }
    override func accessibilityPerformIncrement() -> Bool { now { $0.step(0.1) } }
    override func accessibilityPerformDecrement() -> Bool { now { $0.step(-0.1) } }

    /// Selects its zoom, as a click does; on the playhead it plays or pauses.
    override func accessibilityPerformPress() -> Bool {
        now { held in if held.part == .playhead { held.model.togglePlay() } else { held.model.choose(held.part) } }
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let held = held, (isZoom, isPlayhead) = now { ($0.part.zoomID != nil, $0.part == .playhead) }
        func action(_ name: String, _ work: @escaping @MainActor (Held) -> Void) -> [NSAccessibilityCustomAction] {
            [NSAccessibilityCustomAction(name: name) {
                MainActor.assumeIsolated { work(held) }
                return true
            }]
        }
        if isZoom {
            return action(T.deleteZoom) {
                $0.model.choose($0.part)
                $0.model.deleteSelected()
            }
        }
        return isPlayhead ? action(T.addZoom) { $0.model.addZoom(at: $0.model.time) } : nil
    }
}
