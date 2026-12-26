import AppKit

/// A short message at the top right, for what the person can't see for themselves: the menu bar icon under the notch.
/// It takes no focus and goes by itself; a click does what it offers.
@MainActor
final class Notice {
    private var panel: NSPanel?
    private var timer: Timer?
    static let duration: TimeInterval = 12

    /// `stays`: until it is clicked, for what the person has to know and may not be there to see.
    func show(title: String, detail: String, on screen: NSScreen, stays: Bool = false, onClick: (() -> Void)?) {
        dismiss()
        let view = NoticeView(title: title, detail: detail) { [weak self] in
            self?.dismiss()
            onClick?()
        }
        let area = screen.visibleFrame
        let panel = NSPanel(contentRect: CGRect(x: area.maxX - view.frame.width - 16, y: area.maxY - view.frame.height - 12, width: view.frame.width, height: view.frame.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderFrontRegardless()
        self.panel = panel
        Patience.say([title, detail])
        guard !stays else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Patience.time(Self.duration), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
        Memory.releaseSoon()
    }
}

final class NoticeView: NSView {
    private let onClick: () -> Void

    init(title: String, detail: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        let width: CGFloat = 320, padding: CGFloat = 14
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0.13, alpha: 0.98)
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = CGColor(gray: 1, alpha: 0.16)
        func label(_ text: String, _ font: NSFont, _ brightness: CGFloat) -> NSTextField {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = font
            label.textColor = NSColor(white: 1, alpha: brightness)
            label.isSelectable = false
            label.preferredMaxLayoutWidth = width - 2 * padding
            label.setFrameSize(label.sizeThatFits(CGSize(width: width - 2 * padding, height: 400)))
            addSubview(label)
            return label
        }
        let body = label(detail, .systemFont(ofSize: 12), 0.8), head = label(title, .systemFont(ofSize: 13, weight: .semibold), 1)
        body.setFrameOrigin(CGPoint(x: padding, y: padding))
        head.setFrameOrigin(CGPoint(x: padding, y: body.frame.maxY + 4))
        setFrameSize(CGSize(width: width, height: head.frame.maxY + padding))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(title). \(detail)")
        // Its label says both texts already.
        setAccessibilityChildren([])
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick() }
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
}
