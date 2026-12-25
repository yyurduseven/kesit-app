import AppKit
import KesitWords

/// The film from left to right: the recording with its two trimming handles, the clicks on it, and the zooms below.
@MainActor
final class TimelineView: NSView {
    private let model: FilmModel
    private let side: CGFloat = 18, ruler: CGFloat = 20, bar: CGFloat = 46, lane: CGFloat = 30, gap: CGFloat = 8
    static let height: CGFloat = 20 + 46 + 8 + 30 + 14

    private enum Grip { case playhead, trimStart, trimEnd, zoom(Zoom, from: Double), zoomStart(Zoom), zoomEnd(Zoom) }
    private var grip: Grip?

    init(model: FilmModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(T.zooms)
        observe()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    /// Draws again whenever something it shows has changed.
    private func observe() {
        withObservationTracking {
            _ = (model.edit, model.time, model.selected, model.strip.count)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.needsDisplay = true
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
        NSColor(white: 1, alpha: 0.05).setFill()
        NSBezierPath(roundedRect: CGRect(x: side, y: ruler + bar + gap, width: room, height: lane), xRadius: 7, yRadius: 7).fill()
        for zoom in model.edit.zooms { draw(zoom) }
        if model.edit.zooms.isEmpty {
            text(T.addZoomHere, 11, .init(white: 1, alpha: 0.45), at: CGPoint(x: side + 12, y: ruler + bar + gap + 8))
        }
        // The playhead.
        let place = x(model.time)
        NSColor.white.setFill()
        CGRect(x: place - 0.75, y: 6, width: 1.5, height: ruler + bar + gap + lane - 4).fill()
        NSBezierPath(roundedRect: CGRect(x: place - 5, y: 4, width: 10, height: 12), xRadius: 4, yRadius: 4).fill()
    }

    private func draw(_ zoom: Zoom) {
        let frame = frame(zoom), isSelected = zoom.id == model.selected
        let shape = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        (isSelected ? NSColor.controlAccentColor : NSColor.controlAccentColor.withAlphaComponent(0.55)).setFill()
        shape.fill()
        if isSelected {
            NSColor.white.setStroke()
            shape.lineWidth = 1.5
            shape.stroke()
        }
        NSColor(white: 1, alpha: 0.7).setFill()
        for edge in [frame.minX + 4, frame.maxX - 6] where frame.width > 24 { NSBezierPath(roundedRect: CGRect(x: edge, y: frame.midY - 6, width: 2, height: 12), xRadius: 1, yRadius: 1).fill() }
        let title = Words.decimal(zoom.scale) + "×"
        if frame.width > 46 { text(title, 11, .white, at: CGPoint(x: frame.minX + 12, y: frame.midY - 7)) }
    }

    private func drawRuler() {
        // A mark every so many seconds that they stay readable.
        let steps = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300], step = steps.first { room * $0 / model.duration > 52 } ?? 600
        for time in stride(from: 0, through: model.duration, by: step) {
            NSColor(white: 1, alpha: 0.18).setFill()
            CGRect(x: x(time), y: ruler - 6, width: 1, height: 4).fill()
            guard x(time) + 34 < bounds.width else { continue }
            text(Self.clock(time, tenths: step < 1), 9.5, .init(white: 1, alpha: 0.45), at: CGPoint(x: x(time) + 3, y: 2))
        }
    }

    private func text(_ string: String, _ size: CGFloat, _ color: NSColor, at point: CGPoint) {
        (string as NSString).draw(at: point, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: color])
    }

    static func clock(_ time: Double, tenths: Bool) -> String {
        // Tenths first: 120 steps of a sixtieth are 1.9999999999999978, which would read "0:01,10".
        let count = Int(time * 10 + 0.001), whole = count / 10
        return String(format: "%d:%02d", whole / 60, whole % 60) + (tenths ? "\(Words.locale.decimalSeparator ?? ".")\(count % 10)" : "")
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
        window?.makeFirstResponder(nil)
        model.beginDrag()
        let point = convert(event.locationInWindow, from: nil), taken = grip(at: point)
        grip = taken
        switch taken {
        case let .zoom(zoom, _), let .zoomStart(zoom), let .zoomEnd(zoom):
            model.pause()
            model.selected = zoom.id
            // To where the zoom has arrived, so it can be seen.
            if model.time < zoom.start || model.time > zoom.end { model.seek(to: min(zoom.end, zoom.start + 1)) }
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
        case .trimStart:
            model.change("bas") { $0.trimStart = max(0, min(now, $0.kept(of: duration).upperBound - 0.5)) }
            model.seek(to: model.kept.lowerBound)
        case .trimEnd:
            model.change("son") { edit in
                let end = min(duration, max(now, edit.trimStart + 0.5))
                edit.trimEnd = duration - end < 0.02 ? nil : end
            }
            model.seek(to: model.kept.upperBound)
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
