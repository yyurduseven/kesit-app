import AppKit
@preconcurrency import AVFoundation
import Metal
import QuartzCore

/// The film as it will look, drawn by the same renderer that writes it. With a zoom chosen, a click or a drag says
/// where it looks.
@MainActor
final class FilmPreviewView: NSView {
    private let model: FilmModel
    private let renderer: FilmRenderer
    private let film = CAMetalLayer()
    private let look = CAShapeLayer(), shade = CAShapeLayer()
    private var link: CADisplayLink?
    /// The recorded picture last decoded. Its memory is held as long as its texture is drawn.
    private var current: (buffer: CVPixelBuffer, texture: CVMetalTexture)?
    private var plan: (edit: FilmEdit, canvas: CGSize, isFlat: Bool, plan: FilmPlan)?
    private var watch: NSObjectProtocol?

    init(model: FilmModel, renderer: FilmRenderer) {
        (self.model, self.renderer) = (model, renderer)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0.075, alpha: 1)
        film.device = renderer.device
        film.pixelFormat = FilmRenderer.pixelFormat
        film.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        film.framebufferOnly = true
        film.cornerRadius = 4
        film.masksToBounds = true
        layer?.addSublayer(film)
        shade.fillColor = CGColor(gray: 0, alpha: 0.5)
        shade.fillRule = .evenOdd
        look.fillColor = nil
        look.strokeColor = NSColor.systemYellow.cgColor
        look.lineWidth = 2
        for mark in [shade, look] {
            mark.isHidden = true
            mark.actions = ["path": NSNull(), "hidden": NSNull()]
            layer?.addSublayer(mark)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(T.preview)
    }

    required init?(coder: NSCoder) { nil }

    /// A click plays, or with a zoom chosen says where it looks. VoiceOver can do both without a place to click on.
    override func accessibilityPerformPress() -> Bool {
        model.togglePlay()
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard model.selectedZoom != nil else { return nil }
        return [(T.lookLeft, -0.1, 0.0), (T.lookRight, 0.1, 0), (T.lookUp, 0, -0.1), (T.lookDown, 0, 0.1)].map { name, x, y in
            NSAccessibilityCustomAction(name: name) { [model] in
                model.look(byX: x, y: y)
                return true
            }
        }
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = window.map { _ in displayLink(target: self, selector: #selector(tick)) }
        link?.add(to: .main, forMode: .common)
    }

    override func layout() {
        super.layout()
        place()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        place()
    }

    /// The film in the middle, as large as fits.
    private func place() {
        let size = model.edit.format.size, room = bounds.insetBy(dx: 28, dy: 24)
        guard room.width > 10, room.height > 10 else { return }
        let factor = min(room.width / size.width, room.height / size.height), shown = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        let frame = CGRect(x: ((bounds.width - shown.width) / 2).rounded(), y: ((bounds.height - shown.height) / 2).rounded(), width: shown.width, height: shown.height)
        let scale = window?.backingScaleFactor ?? 2
        guard film.frame != frame || film.contentsScale != scale else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        film.frame = frame
        film.contentsScale = scale
        film.drawableSize = CGSize(width: shown.width * scale, height: shown.height * scale)
        CATransaction.commit()
        model.needsDrawing = true
    }

    @objc private func tick() {
        model.follow()
        if plan?.edit.format != model.edit.format { place() }
        let output = model.output
        let time = model.isPlaying ? output.itemTime(forHostTime: CACurrentMediaTime()) : model.player.currentTime()
        if output.hasNewPixelBuffer(forItemTime: time), let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil), let texture = try? renderer.texture(for: buffer) {
            current = (buffer, texture)
            model.needsDrawing = true
        }
        guard model.needsDrawing || model.isPlaying, film.drawableSize.width > 1, let drawable = film.nextDrawable(), let commands = renderer.queue.makeCommandBuffer() else { return }
        model.needsDrawing = false
        let plan = currentPlan(), kept = Shared(current)
        renderer.draw(plan, at: model.isPlaying ? time.seconds : model.time, picture: current.flatMap { CVMetalTextureGetTexture($0.texture) }, to: drawable.texture, with: commands)
        commands.present(drawable)
        commands.addCompletedHandler { _ in withExtendedLifetime(kept) {} }
        commands.commit()
        showPlace(plan)
    }

    private func currentPlan() -> FilmPlan {
        let canvas = film.drawableSize, isFlat = model.isPlacing
        if let plan, plan.edit == model.edit, plan.canvas == canvas, plan.isFlat == isFlat { return plan.plan }
        var edit = model.edit
        if isFlat { edit.zooms = [] }
        let made = FilmPlan(edit: edit, track: model.track, picture: model.pictureSize, scale: model.scale, duration: model.duration, canvas: canvas)
        plan = (model.edit, canvas, isFlat, made)
        renderer.folder = model.project.folder
        return made
    }

    // MARK: Where a zoom looks

    /// While it is chosen: the part the film will show, bright, the rest dark.
    private func showPlace(_ plan: FilmPlan) {
        guard model.isPlacing, let zoom = model.selectedZoom, let x = zoom.x, let y = zoom.y else {
            look.isHidden = true
            shade.isHidden = true
            return
        }
        let factor = film.frame.width / plan.layout.canvas.width, whole = plan.frame(at: model.time)
        let focus = plan.layout.reachable(CGPoint(x: x, y: y), scale: zoom.scale)
        let size = CGSize(width: plan.layout.canvas.width / zoom.scale, height: plan.layout.canvas.height / zoom.scale)
        let middle = CGPoint(x: whole.minX + focus.x * whole.width, y: whole.minY + focus.y * whole.height)
        let seen = CGRect(x: film.frame.minX + (middle.x - size.width / 2) * factor, y: film.frame.minY + (middle.y - size.height / 2) * factor, width: size.width * factor, height: size.height * factor)
        let path = CGMutablePath()
        path.addRect(film.frame)
        path.addRect(seen.intersection(film.frame))
        shade.path = path
        look.path = CGPath(roundedRect: seen, cornerWidth: 4, cornerHeight: 4, transform: nil)
        look.isHidden = false
        shade.isHidden = false
    }

    /// Where the button went down, in the film, and the place of the recorded picture that was seen there.
    private var pressed: (point: CGPoint, place: CGPoint)?

    private func pointInFilm(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil), factor = film.drawableSize.width / film.frame.width
        return CGPoint(x: (point.x - film.frame.minX) * factor, y: (point.y - film.frame.minY) * factor)
    }

    private func look(at place: CGPoint) {
        guard let zoom = model.selectedZoom else { return }
        model.change("yer \(zoom.id)") { edit in
            guard let index = edit.zooms.firstIndex(where: { $0.id == zoom.id }) else { return }
            (edit.zooms[index].x, edit.zooms[index].y) = (max(0, min(1, place.x)), max(0, min(1, place.y)))
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        guard model.selectedZoom != nil else { return model.togglePlay() }
        model.pause()
        model.beginDrag()
        // The click is meant for what is seen now, which is mostly the zoom itself. After it the whole picture is shown, and
        // a drag goes on from there.
        let point = pointInFilm(event), place = currentPlan().place(seenAt: point, time: model.time)
        pressed = (point, place)
        model.isPlacing = true
        look(at: place)
    }

    override func mouseDragged(with event: NSEvent) {
        guard model.isPlacing, let pressed else { return }
        let point = pointInFilm(event), whole = currentPlan().frame(at: model.time).size
        look(at: CGPoint(x: pressed.place.x + (point.x - pressed.point.x) / whole.width, y: pressed.place.y + (point.y - pressed.point.y) / whole.height))
    }

    override func mouseUp(with event: NSEvent) {
        pressed = nil
        model.isPlacing = false
        model.endDrag()
    }
}
