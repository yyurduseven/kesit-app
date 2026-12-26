import AppKit
import KesitCore

/// The small picture at the bottom right after a capture: three seconds or as long as Settings says, longer with a note under it,
/// for VoiceOver (Patience.swift) and while the pointer is on it. A click
/// opens the drawing tools (or plays the video); a drag takes the file to another app; a button in the corner copies the
/// text in it. Copied text shows its first lines in the same card.
@MainActor
final class PreviewPanel {
    struct Content {
        var picture: CGImage?
        /// Instead of a picture: the start of the text that was copied.
        var text: String?
        let title: String
        let detail: String
        /// Something the person can't see for themselves, under the rest.
        var note: String?
        var file: URL?
    }

    private var panel: NSPanel?
    private var timer: Timer?
    /// The preview went away without a click.
    private var onGone: (() -> Void)?
    static var duration: TimeInterval { duration(hasNote: false) }
    /// With a note there is more to read.
    static func duration(hasNote: Bool, seconds: Int = AppSettings.previewSeconds, isNeeded: Bool = Patience.isNeeded) -> TimeInterval {
        Patience.time(max(TimeInterval(seconds), hasNote ? 9 : 0), isNeeded: isNeeded)
    }
    private var time: TimeInterval = 0
    var frame: CGRect? { panel?.frame }
    /// Which preview this is: one that comes late must not cover a newer one.
    private(set) var count = 0

    /// `onNear`: the pointer has reached the preview, so a click may follow. `onText`: copies the picture's text.
    func show(_ content: Content, on screen: NSScreen, onNear: @escaping () -> Void = {}, onGone: (() -> Void)? = nil, onText: (() -> Void)? = nil,
              onClick: @escaping () -> Void) {
        dismiss()
        count += 1
        self.onGone = onGone
        time = Self.duration(hasNote: content.note != nil)
        let view = PreviewView(content: content, hasTextButton: onText != nil)
        let panel = NSPanel(contentRect: Geometry.previewFrame(size: view.frame.size, visibleFrame: screen.visibleFrame),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.colorSpace = .sRGB
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        view.onClick = { [weak self] in
            self?.onGone = nil
            self?.dismiss()
            onClick()
        }
        view.onText = { [weak self] in
            self?.dismiss()
            onText?()
        }
        view.onHover = { [weak self] inside in
            if inside { onNear() }
            inside ? self?.stopTimer() : self?.startTimer()
        }
        view.onDragEnd = { [weak self] taken in taken ? self?.dismiss() : self?.startTimer() }
        self.panel = panel
        panel.orderFrontRegardless()
        startTimer()
        Patience.say([content.title, content.detail, content.note])
    }

    func dismiss() {
        stopTimer()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
        let gone = onGone
        onGone = nil
        gone?()
        Memory.releaseSoon()
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: time, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// The preview's picture over two short lines.
final class PreviewView: NSView, NSDraggingSource {
    var onClick: (() -> Void)?
    var onText: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onDragEnd: ((Bool) -> Void)?
    private let content: PreviewPanel.Content
    private var pressed: NSEvent?
    private let picture = NSView()
    private let detail: NSTextField
    private var textButton: CardButton?

    init(content: PreviewPanel.Content, hasTextButton: Bool = false) {
        self.content = content
        detail = Self.label(content.detail, .systemFont(ofSize: 11), 0.75)
        let box = CGSize(width: content.note == nil ? 208 : 244, height: 130), padding: CGFloat = 8
        let note = content.note.map { text in
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.textColor = NSColor(white: 1, alpha: 0.92)
            label.isSelectable = false
            label.setFrameSize(label.sizeThatFits(CGSize(width: box.width - 4, height: 200)))
            return label
        }
        // The two lines, over the note and a line that parts them.
        let below = note.map { $0.frame.height + 15 } ?? 0, textHeight = 38 + below
        super.init(frame: CGRect(x: 0, y: 0, width: box.width + 2 * padding, height: 0))
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0.13, alpha: 0.98)
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = CGColor(gray: 1, alpha: 0.16)

        let words = content.text.map { text in
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.textColor = NSColor(white: 1, alpha: 0.92)
            label.isSelectable = false
            label.maximumNumberOfLines = 7
            label.cell?.truncatesLastVisibleLine = true
            return label
        }
        let wordsHeight = words.map { min(box.height, $0.sizeThatFits(CGSize(width: box.width - 16, height: box.height - 14)).height + 14) }
        let pixels = CGSize(width: content.picture?.width ?? 1, height: content.picture?.height ?? 1)
        // The picture is at most twice the box in pixels, for Retina.
        let size = Geometry.fitted(pixels, in: box)
        // A message about text that isn't there yet, or at all, is only its two lines.
        let isMessage = content.picture == nil && content.text == nil && content.file == nil
        let area = CGSize(width: box.width, height: isMessage ? 0 : wordsHeight ?? min(box.height, max(size.height, 48)))
        setFrameSize(CGSize(width: box.width + 2 * padding, height: area.height + (isMessage ? 2 : padding) + textHeight))
        picture.isHidden = isMessage
        picture.frame = CGRect(x: padding, y: textHeight, width: area.width, height: area.height)
        picture.wantsLayer = true
        picture.layer?.contents = content.picture
        picture.layer?.contentsGravity = size.width < box.width && size.height < area.height ? .center : .resizeAspect
        picture.layer?.contentsScale = 1
        picture.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.35)
        picture.layer?.cornerRadius = 6
        picture.layer?.masksToBounds = true
        addSubview(picture)
        if let words {
            words.frame = picture.frame.insetBy(dx: 8, dy: 7)
            addSubview(words)
        }

        let title = Self.label(content.title, .systemFont(ofSize: 12, weight: .semibold), 1)
        let room = box.width - 4 - (hasTextButton ? 30 : 0)
        title.frame = CGRect(x: padding + 2, y: below + 18, width: room, height: 16)
        detail.frame = CGRect(x: padding + 2, y: below + 4, width: room, height: 14)
        if let note {
            note.setFrameOrigin(CGPoint(x: padding + 2, y: 8))
            addSubview(note)
            let line = NSView(frame: CGRect(x: padding + 2, y: below - 1, width: box.width - 4, height: 1))
            line.wantsLayer = true
            line.layer?.backgroundColor = CGColor(gray: 1, alpha: 0.16)
            addSubview(line)
        }
        addSubview(title)
        addSubview(detail)
        if hasTextButton {
            let button = CardButton(symbol: "text.viewfinder", name: L.previewText) { [weak self] in self?.onText?() }
            button.onHover = { [weak self] inside in self?.detail.stringValue = inside ? L.previewText : content.detail }
            button.frame = CGRect(x: frame.width - padding - 26, y: below + 6, width: 26, height: 26)
            addSubview(button)
            textButton = button
        }
        // For VoiceOver two buttons side by side: one inside another can't be reached by itself.
        face.frame = bounds
        face.onPress = { [weak self] in self?.onClick?() }
        face.setAccessibilityLabel([content.title + ".", content.detail + ".", content.note].compactMap { $0 }.joined(separator: " "))
        face.setAccessibilityValue(content.text)
        addSubview(face, positioned: .below, relativeTo: textButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L.appName)
        setAccessibilityChildren([face, textButton].compactMap { $0 })
    }

    required init?(coder: NSCoder) { nil }

    private let face = CardFace()

    /// What VoiceOver finds under the pointer or a finger on the trackpad.
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        // AppKit asks on the main thread, which the compiler isn't told.
        MainActor.assumeIsolated { Found(element: element(at: point)) }.element
    }

    private struct Found: @unchecked Sendable { let element: NSView }

    private func element(at point: NSPoint) -> NSView {
        guard let window, let textButton else { return face }
        return textButton.frame.contains(convert(window.convertPoint(fromScreen: point), from: nil)) ? textButton : face
    }

    private static func label(_ text: String, _ font: NSFont, _ brightness: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = NSColor(white: 1, alpha: brightness)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self))
    }

    /// Whether the pointer is known to be on the card. When the card comes up under it, macOS doesn't say that it entered:
    /// the first thing told is that it left. So its first movement counts; one that only rests there does not keep the card.
    private var isHovered = false

    override func mouseEntered(with event: NSEvent) { hover() }
    override func mouseMoved(with event: NSEvent) { hover() }
    private func hover() {
        guard !isHovered else { return }
        isHovered = true
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if pressed == nil { onHover?(false) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Clicks and drags belong to the whole card, not to its labels.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        let own = convert(point, from: superview)
        return textButton.flatMap { $0.frame.contains(own) ? $0 : nil } ?? self
    }

    override func mouseDown(with event: NSEvent) { pressed = event }

    override func mouseUp(with event: NSEvent) {
        guard pressed != nil else { return }
        pressed = nil
        onClick?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let file = content.file, let start = pressed,
              hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 4 else { return }
        pressed = nil
        onHover?(true)
        beginDraggingSession(with: [FileDrag.item(file, picture: content.picture, frame: picture.frame)], event: start, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnd?(!operation.isEmpty)
    }
}

/// The card without its corner button, as VoiceOver meets it: what a click on it does. The pointer never does: clicks and
/// drags are the card's own.
private final class CardFace: NSView {
    var onPress: (() -> Void)?

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }
}

/// The small button in the preview's corner.
private final class CardButton: NSView {
    var onHover: ((Bool) -> Void)?
    private let onPress: () -> Void

    init(symbol: String, name: String, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = Self.resting
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        let icon = NSImageView(image: image ?? NSImage())
        icon.contentTintColor = .white
        icon.setAccessibilityElement(false)
        icon.frame = CGRect(x: 0, y: 0, width: 26, height: 26)
        addSubview(icon)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
    }

    required init?(coder: NSCoder) { nil }

    private static let resting = CGColor(gray: 1, alpha: 0.12), lit = CGColor(gray: 1, alpha: 0.3)

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Self.lit
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = Self.resting
        onHover?(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() } }
}

@MainActor
enum FileDrag {
    /// A file on its way to another app, shown as a small picture under the pointer.
    static func item(_ file: URL, picture: CGImage?, frame: CGRect) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let size = Geometry.fitted(CGSize(width: picture?.width ?? 64, height: picture?.height ?? 64), in: CGSize(width: 120, height: 90))
        let place = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        item.setDraggingFrame(place, contents: picture.map { NSImage(cgImage: $0, size: size) } ?? NSWorkspace.shared.icon(forFile: file.path))
        return item
    }
}
