import AppKit
import CoreText
import KesitCore
import KesitLook

/// Drawing on a capture, over the screen itself: the screen darkens, the picture stands where it was taken, and one
/// small bar holds the tools. ↩ copies, ⌘S saves, ⎋ leaves everything as it was, and ⇥ goes along the bar. It runs in a
/// process of its own that ends with the drawing (WindowProcess.swift).
@MainActor
final class Editor {
    enum Ending { case copy, save, cancel }

    private var panel: OverlayPanel?
    private var view: EditorView?
    private let completion: (Ending, CGImage?) -> Bool

    /// `origin` is where the picture was on its screen, in the screen's own points. `completion` says whether the picture
    /// is safe; if not, the drawing comes back with a word about it.
    init(image: CGImage, scale: CGFloat, screen: NSScreen, origin: CGPoint?, completion: @escaping (Ending, CGImage?) -> Bool) {
        self.completion = completion
        let panel = OverlayPanel(screen: screen, level: .statusBar)
        let view = EditorView(size: screen.frame.size, image: image, scale: scale, origin: origin)
        view.onEnd = { [weak self] in self?.finish($0) }
        view.onChange = { [weak self] in self?.onChange?() }
        panel.contentView = view
        self.panel = panel
        self.view = view
    }

    /// Everything that takes time, done before the person asks for it.
    func prepare() { view?.addToolbar() }

    func show() {
        guard let panel, let view else { return }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(view.canvas)
        CATransaction.flush()
    }

    var onChange: (() -> Void)?
    var markCount: Int { view?.canvas.markCount ?? 0 }
    var hasKeyboard: Bool { panel?.isKeyWindow ?? false }
    /// On screen, under the pointer's reach and with the keyboard.
    var isReady: Bool {
        guard let panel, let view, panel.isKeyWindow else { return false }
        let middle = panel.convertPoint(toScreen: view.canvas.convert(CGPoint(x: view.canvas.bounds.midX, y: view.canvas.bounds.midY), to: nil))
        return NSWindow.windowNumber(at: middle, belowWindowWithWindowNumber: 0) == panel.windowNumber
    }
    func add(_ marks: [Mark]) { view?.canvas.add(marks) }

    func finish(_ ending: Ending) {
        guard let panel, let view else { return }
        view.canvas.commitText()
        if ending != .cancel { view.canvas.finishMark() }
        let result = ending == .cancel ? nil : view.canvas.flattened()
        // Out of sight at once; writing the file takes a moment.
        panel.orderOut(nil)
        guard completion(ending, result) else {
            // With no room on the disk the marks would be gone with the window.
            view.tell(L.drawingNotWritten, L.drawingNotWrittenDetail)
            return show()
        }
        self.panel = nil
        self.view = nil
        panel.contentView = nil
        panel.close()
        NSCursor.arrow.set()
    }
}

final class EditorView: NSView {
    let canvas: CanvasView
    private var toolbar: ToolbarView?
    private let layoutFor: (CGSize) -> Geometry.EditorLayout
    var onEnd: ((Editor.Ending) -> Void)?
    var onChange: (() -> Void)?

    init(size: CGSize, image: CGImage, scale: CGFloat, origin: CGPoint?) {
        let points = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        layoutFor = { Geometry.editorLayout(imageSize: points, origin: origin, screen: size, toolbar: $0) }
        // Where the picture stands depends only on the bar's height.
        let layout = layoutFor(CGSize(width: 0, height: ToolbarView.height))
        canvas = CanvasView(frame: layout.image, image: image, scale: scale)
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: 0.5)
        let picture = NSView(frame: layout.image)
        picture.wantsLayer = true
        picture.layer?.contents = image
        picture.layer?.contentsGravity = .resize
        picture.layer?.minificationFilter = .trilinear
        addSubview(picture)
        addSubview(canvas)
        canvas.onChange = { [weak self] in self?.refresh() }
    }

    /// Loading the bar's symbols takes longer than showing the picture, so it may come a moment later. The keys and the
    /// first tool work without it.
    func addToolbar() {
        guard toolbar == nil else { return }
        let bar = ToolbarView()
        bar.setFrameOrigin(layoutFor(bar.frame.size).toolbar.origin)
        bar.onTool = { [weak self] in self?.choose($0) }
        bar.onUndo = { [weak self] in self?.canvas.undo() }
        bar.onEnd = { [weak self] in self?.onEnd?($0) }
        addSubview(bar)
        toolbar = bar
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var notice: NoticeView?

    /// A message at the top right of the drawing itself: a window of its own would lie under it.
    func tell(_ title: String, _ detail: String) {
        notice?.removeFromSuperview()
        let view = NoticeView(title: title, detail: detail) { [weak self] in
            self?.notice?.removeFromSuperview()
            self?.notice = nil
        }
        // Below the menu bar and the notch.
        view.setFrameOrigin(CGPoint(x: bounds.maxX - view.frame.width - 16, y: bounds.maxY - view.frame.height - 50))
        addSubview(view)
        notice = view
    }

    private func refresh() {
        // A button that can't be pressed any more gives the keys back to the picture. The next one along is Copy, and a space
        // pressed once too often would end the drawing.
        if !canvas.canUndo, let button = window?.firstResponder as? BarButton, button === toolbar?.undo { window?.makeFirstResponder(canvas) }
        toolbar?.show(tool: canvas.tool, canUndo: canvas.canUndo)
        onChange?()
    }

    /// The keys, before anything else sees them. The app has no menu bar of its own to carry them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let writing = canvas.isWriting
        switch (key, flags) {
        case ("s", .command): onEnd?(.save)
        case ("c", .command) where !writing: onEnd?(.copy)
        case ("z", .command) where !writing: canvas.undo()
        case ("z", [.command, .shift]) where !writing: canvas.redo()
        case ("c", .command), ("v", .command), ("x", .command), ("a", .command), ("z", .command):
            return canvas.sendToText(key)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        // ⎋ or ↩ held a moment too long ends the text being written; its repeats must not end the drawing as well.
        guard !event.isARepeat else { return }
        switch event.keyCode {
        case 36, 76: onEnd?(.copy)
        case 53: onEnd?(.cancel)
        case 48: moveFocus(by: event.modifierFlags.contains(.shift) ? -1 : 1)
        default:
            if let number = event.charactersIgnoringModifiers.flatMap(Int.init), let tool = Tool(rawValue: number - 1) {
                choose(tool)
            }
        }
    }

    /// On the screen the bar shows which it is; VoiceOver is told.
    private func choose(_ tool: Tool) {
        canvas.tool = tool
        Patience.say([L.tool(tool)])
    }

    /// ⇥ goes from the picture along the bar and back to the picture, ⇧⇥ the other way, whether or not the Mac's keyboard
    /// navigation is on: nothing else in this window could want the key.
    private func moveFocus(by step: Int) {
        guard let window, let toolbar else { return }
        let stops = [canvas] + toolbar.stops, now = stops.firstIndex { $0 === window.firstResponder } ?? 0
        window.makeFirstResponder(stops[(now + step + stops.count) % stops.count])
    }

    /// A click beside the picture finishes the text being written.
    override func mouseDown(with event: NSEvent) { canvas.commitText() }
}

/// What is drawn on the picture, by the same code that makes the file (KesitCore's Renderer). The picture itself is a layer
/// below: painting a whole screen's pixels again at every step of a drag would lag behind the pointer.
final class CanvasView: NSView, NSTextViewDelegate {
    var onChange: (() -> Void)?
    var tool: Tool = .arrow {
        didSet {
            commitText()
            window?.invalidateCursorRects(for: self)
            onChange?()
        }
    }

    private var renderer: Renderer
    private var drawing = Drawing()
    /// The mark under the pointer, not finished yet.
    private var draft: Mark?
    private var start: CGPoint?
    private var writer: NSTextView?
    private var writerOrigin: CGPoint?

    init(frame: CGRect, image: CGImage, scale: CGFloat) {
        renderer = Renderer(image: image, scale: scale)
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = CGColor(gray: 1, alpha: 0.35)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L.drawingPicture)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: tool == .text ? .iBeam : .crosshair) }

    var canUndo: Bool { drawing.canUndo }
    var markCount: Int { drawing.marks.count }
    var isWriting: Bool { writer != nil }
    /// Points on screen per image pixel.
    private var zoom: CGFloat { bounds.width / CGFloat(renderer.image.width) }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.scaleBy(x: zoom, y: zoom)
        renderer.drawMarks(drawing.marks + (draft.map { [$0] } ?? []), in: context)
    }

    func flattened() -> CGImage? { renderer.flattened(drawing.marks) }

    /// For the drawn previews.
    func add(_ marks: [Mark]) {
        marks.forEach { drawing.add($0) }
        changed()
    }

    private func changed() {
        needsDisplay = true
        onChange?()
    }

    /// In the middle of a drag it takes back what is being drawn, not the mark before it.
    func undo() {
        guard start == nil else {
            draft = nil
            start = nil
            return changed()
        }
        commitText()
        drawing.undo()
        changed()
    }

    func redo() {
        drawing.redo()
        changed()
    }

    // MARK: Drawing with the pointer

    private func pixel(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(point.x, 0), bounds.width) / zoom, y: min(max(point.y, 0), bounds.height) / zoom)
    }

    override func mouseDown(with event: NSEvent) {
        let wasWriting = isWriting
        commitText()
        let point = pixel(event)
        guard tool != .text else {
            if !wasWriting { write(at: point) }
            return
        }
        start = point
        if tool == .pen { draft = .pen([point]) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = pixel(event), rect = Geometry.rect(from: start, to: point)
        switch tool {
        case .arrow: draft = .arrow(from: start, to: point)
        case .box: draft = .box(rect)
        case .highlight: draft = .highlight(rect)
        case .blur:
            // One seed for the whole drag, or the blur would flicker.
            if case .blur(_, let seed) = draft { draft = .blur(rect, seed: seed) } else { draft = .blur(rect, seed: .random(in: .min ... .max)) }
        case .pen:
            if case .pen(let points) = draft { draft = .pen(points + [point]) }
        case .text: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { finishMark() }

    /// What can be seen is what is copied and saved: ↩ before the button was let go once left a blur out, and the text
    /// under it readable.
    func finishMark() {
        guard start != nil else { return }
        if let draft, !draft.isEmpty(scale: renderer.scale) { drawing.add(draft) }
        draft = nil
        start = nil
        changed()
    }

    // MARK: Text

    private func write(at point: CGPoint) {
        let font = Renderer.font(scale: renderer.scale * zoom) as NSFont
        let height = Renderer.lineHeight(scale: renderer.scale * zoom)
        // Inside the picture, with room for a short word before its right edge: what stands outside is cut off in the file.
        let place = CGPoint(x: max(0, min(point.x * zoom, bounds.width - 60)), y: max(0, min(point.y * zoom - height / 2, bounds.height - height)))
        let view = NSTextView(frame: CGRect(x: place.x, y: place.y, width: max(20, bounds.width - place.x), height: height))
        // Each text undoes its own typing only. The window's undo manager would still hold that of the text before.
        textUndo = UndoManager()
        view.delegate = self
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.font = font
        view.textColor = NSColor(cgColor: Renderer.red)
        view.insertionPointColor = NSColor(cgColor: Renderer.red) ?? .red
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        addSubview(view)
        writer = view
        writerOrigin = CGPoint(x: place.x / zoom, y: place.y / zoom)
        window?.makeFirstResponder(view)
    }

    private var textUndo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    /// ↩ finishes the text, ⇧↩ starts a new line, ⎋ drops it.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
            commitText()
        case #selector(NSResponder.cancelOperation(_:)):
            textView.string = ""
            commitText()
        default: return false
        }
        return true
    }

    func commitText() {
        guard let writer, let origin = writerOrigin else { return }
        self.writer = nil
        writerOrigin = nil
        let mark = Mark.text(writer.string, at: renderer.fitted(origin, for: writer.string))
        writer.delegate = nil
        writer.removeFromSuperview()
        window?.makeFirstResponder(self)
        if !mark.isEmpty(scale: renderer.scale) { drawing.add(mark) }
        changed()
    }

    /// Copy, paste and the like while writing; there is no Edit menu to send them.
    func sendToText(_ key: String) -> Bool {
        guard let writer else { return false }
        switch key {
        case "c": writer.copy(nil)
        case "v": writer.pasteAsPlainText(nil)
        case "x": writer.cut(nil)
        case "a": writer.selectAll(nil)
        case "z": textUndo.undo()
        default: return false
        }
        return true
    }
}

/// The one bar: six tools, undo, then copy, save and leave.
final class ToolbarView: NSView {
    static let height: CGFloat = 44
    var onTool: ((Tool) -> Void)?
    var onUndo: (() -> Void)?
    var onEnd: ((Editor.Ending) -> Void)?
    private var tools: [Tool: BarButton] = [:]
    private(set) var undo: BarButton?
    private let ring = FocusRing()
    static let ground = NSColor(white: 0.13, alpha: 0.98)

    /// Where ⇥ stops, from left to right: every button that can be pressed now.
    var stops: [NSView] { subviews.filter { ($0 as? BarButton)?.isEnabled == true } }

    init() {
        super.init(frame: .zero)
        // Dark whatever the Mac is set to, and so are the colors on it.
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = Self.ground.cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = CGColor(gray: 1, alpha: 0.16)
        var x: CGFloat = 6
        func add(_ button: BarButton) {
            button.setFrameOrigin(CGPoint(x: x, y: 6))
            button.onFocus = { [weak self, weak button] isFocused in self?.ring.surround(isFocused ? button : nil) }
            addSubview(button)
            x += button.frame.width + 2
        }
        func divide() {
            let line = NSView(frame: CGRect(x: x + 4, y: 12, width: 1, height: 20))
            line.wantsLayer = true
            line.layer?.backgroundColor = CGColor(gray: 1, alpha: 0.2)
            addSubview(line)
            x += 11
        }
        for tool in Tool.allCases {
            let button = BarButton(symbol: Self.symbol(tool), name: L.tool(tool), key: "\(tool.rawValue + 1)") { [weak self] in self?.onTool?(tool) }
            // One of them is always on; VoiceOver says which.
            button.setAccessibilityRole(.radioButton)
            button.isChosen = false
            tools[tool] = button
            add(button)
        }
        divide()
        let undo = BarButton(symbol: "arrow.uturn.backward", name: L.undo, key: "⌘Z") { [weak self] in self?.onUndo?() }
        self.undo = undo
        add(undo)
        divide()
        add(BarButton(symbol: "doc.on.doc", name: L.copy, key: "↩", title: L.copy) { [weak self] in self?.onEnd?(.copy) })
        add(BarButton(symbol: "square.and.arrow.down", name: L.save, key: "⌘S", title: L.save) { [weak self] in self?.onEnd?(.save) })
        add(BarButton(symbol: "xmark", name: L.cancel, key: "⎋") { [weak self] in self?.onEnd?(.cancel) })
        setFrameSize(CGSize(width: x + 4, height: Self.height))
        addSubview(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(L.drawingTools)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func mouseDown(with event: NSEvent) {}

    func show(tool: Tool, canUndo: Bool) {
        for (each, button) in tools { button.isChosen = each == tool }
        undo?.isEnabled = canUndo
    }

    nonisolated static func symbol(_ tool: Tool) -> String {
        switch tool {
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .pen: "scribble"
        case .text: "textformat"
        case .highlight: "highlighter"
        case .blur: "checkerboard.rectangle"
        }
    }
}

/// The bar's symbols as pictures. Opening macOS's symbol library takes a third of a second, so the drawing's process does
/// it beside everything else (EarlyPicture); whoever asks first draws them, and the rest wait for that.
enum BarSymbols {
    static let size = CGSize(width: 20, height: 20)
    private static let names = Tool.allCases.map(ToolbarView.symbol) + ["arrow.uturn.backward", "doc.on.doc", "square.and.arrow.down", "xmark"]

    static let drawn: [String: CGImage] = {
        // Three pixels a point: sharp on every display.
        let scale = 3, side = Int(size.width) * scale
        var pictures: [String: CGImage] = [:]
        for name in names {
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            // Every symbol centered on the same square, so that the names beside them share one baseline.
            image.draw(in: CGRect(x: (size.width - image.size.width) / 2, y: (size.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
            NSGraphicsContext.restoreGraphicsState()
            pictures[name] = context.makeImage()
        }
        return pictures
    }()

    static func load() { _ = drawn }
}

/// Where the keys go in the bar: a white line around the button, on the bar's dark ground, so it is seen beside every color
/// a chosen tool can have.
private final class FocusRing: NSView {
    static let width: CGFloat = 2

    init() {
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    func surround(_ button: NSView?) {
        isHidden = button == nil
        if let button { frame = button.frame.insetBy(dx: -Self.width, dy: -Self.width) }
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: Self.width / 2, dy: Self.width / 2), xRadius: BarButton.corner + 1, yRadius: BarButton.corner + 1)
        path.lineWidth = Self.width
        NSColor.white.setStroke()
        path.stroke()
    }
}

/// A flat button for the dark bar: a symbol, or a symbol with its name. Space or ↩ presses the one that has the keys.
final class BarButton: NSButton {
    static let corner: CGFloat = 7
    /// The color of what is chosen, which the person sets for their Mac; the drawings try others.
    static var accent = NSColor.controlAccentColor
    private let run: () -> Void
    fileprivate var onFocus: ((Bool) -> Void)?
    var isChosen = false {
        didSet {
            var ground: NSColor?
            if isChosen { NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { ground = Self.accent.usingColorSpace(.sRGB) } }
            layer?.backgroundColor = ground?.cgColor
            // White on a yellow or green Mac could hardly be seen.
            contentTintColor = ground.map { Contrast.ink(on: $0, needs: Contrast.mark) } ?? .white
            setAccessibilityValue(isChosen ? 1 : 0)
        }
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.35 }
    }

    init(symbol: String, name: String, key: String, title: String? = nil, run: @escaping () -> Void) {
        self.run = run
        super.init(frame: CGRect(x: 0, y: 0, width: 34, height: 32))
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Self.corner
        focusRingType = .none
        image = Self.picture(symbol, name)
        contentTintColor = .white
        imagePosition = title == nil ? .imageOnly : .imageLeading
        imageHugsTitle = true
        if let title {
            attributedTitle = NSAttributedString(string: " " + title, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
            ])
            setFrameSize(CGSize(width: ceil(intrinsicContentSize.width) + 14, height: 32))
        } else {
            self.title = ""
        }
        toolTip = "\(name) (\(key))"
        setAccessibilityLabel(name)
        target = self
        action = #selector(pressed)
    }

    required init?(coder: NSCoder) { nil }

    /// A click only presses it: the keys stay with the picture, and no ring comes up for a hand on the mouse.
    override var acceptsFirstResponder: Bool { isEnabled && NSApp.currentEvent?.type != .leftMouseDown }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocus?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onFocus?(false)
        return true
    }

    /// ↩ too: elsewhere in the drawing it copies and closes, which nobody who has gone to a button means. A key held down
    /// presses once.
    override func keyDown(with event: NSEvent) {
        guard [36, 49, 76].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        if !event.isARepeat { performClick(nil) }
    }

    private static func picture(_ symbol: String, _ name: String) -> NSImage? {
        guard let drawn = BarSymbols.drawn[symbol] else { return NSImage(systemSymbolName: symbol, accessibilityDescription: name) }
        let image = NSImage(cgImage: drawn, size: BarSymbols.size)
        image.isTemplate = true
        image.accessibilityDescription = name
        return image
    }

    @objc private func pressed() { run() }
}
