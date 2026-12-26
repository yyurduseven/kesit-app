import AppKit
import KesitCore
import KesitLook

/// What a new person sees once, after the first launch: where Kesit is, why it asks for the screen and what happens if they
/// say no, whether it should start with the Mac, and the shortcuts, with those another app has already. Nothing is decided
/// for them: the box is off until they tick it. It runs in the Settings window's kind of process and goes with it.
final class WelcomeView: NSView, OwnWindowContent {
    private let state = NSTextField(labelWithString: "")
    private let allow = NSButton(title: L.welcomeAllow, target: nil, action: nil)
    private let hint = WelcomeView.text(L.welcomePermissionNo, size: 11)
    private let login = NSButton(checkboxWithTitle: L.welcomeLogin, target: nil, action: nil)
    private let shortcutsHint = WelcomeView.text(L.welcomeShortcutsDetail, size: 11)
    private var keys: [(action: Action, field: NSTextField)] = []
    private var clock: Timer?

    /// Whether a new process of Kesit may see the screen; one that runs already may not have noticed.
    private var isAllowed = Permissions.screenRecording
    private var wasAsked = false
    private var isLooking = false

    static let width: CGFloat = 420

    init() {
        super.init(frame: .zero)
        allow.target = self
        allow.action = #selector(ask)
        let done = NSButton(title: L.welcomeDone, target: self, action: #selector(finish)), settings = NSButton(title: L.settings, target: self, action: #selector(openSettings))
        done.keyEquivalent = "\r"

        let icon = NSImageView(image: Bundle.main.image(forResource: "AppIcon") ?? NSImage())
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        icon.setAccessibilityElement(false)
        let small = NSImageView(image: StatusMenu.icon() ?? NSImage())
        small.contentTintColor = .labelColor
        small.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: L.welcomeTitle)
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        let head = Self.row([title, small], spacing: 7), words = Self.column([head, Self.text(L.welcomeDetail, size: 13, width: Self.width - 80)], spacing: 4)
        let top = Self.row([icon, words], spacing: 16)

        let permission = Self.row([Self.title(L.welcomePermission), Self.space(), state, allow], spacing: 8)
        permission.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        let grid = NSGridView()
        grid.rowSpacing = 5
        grid.columnSpacing = 10
        let actions: [Action] = [.areaCopy, .areaSave, .fullScreen, .window, .videoArea, .text]
        for index in stride(from: 0, to: actions.count, by: 2) {
            grid.addRow(with: actions[index...min(index + 1, actions.count - 1)].flatMap { action -> [NSView] in
                let key = NSTextField(labelWithString: "")
                key.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                keys.append((action, key))
                return [key, NSTextField(labelWithString: action.name)]
            })
        }
        for (index, width) in [44.0, 156, 44].enumerated() { grid.column(at: index).width = width }
        // Not stretched to the window's width, which would pull the keys away from their names.
        grid.setContentHuggingPriority(.required, for: .horizontal)

        let bottom = Self.row([settings, Self.space(), done], spacing: 8)
        bottom.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        let all = Self.column([
            top, Self.line(),
            Self.column([permission, Self.text(L.welcomePermissionWhy, size: 12), hint], spacing: 5), Self.line(),
            Self.column([login, Self.text(L.welcomeLoginDetail, size: 11)], spacing: 4), Self.line(),
            Self.column([Self.title(L.welcomeShortcuts), grid, shortcutsHint], spacing: 7), bottom,
        ], spacing: 14)
        all.translatesAutoresizingMaskIntoConstraints = false
        addSubview(all)
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: topAnchor, constant: 22), all.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            all.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 26), all.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -26),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    // MARK: What it shows

    func refresh() { show(isAllowed: isAllowed || Permissions.screenRecording, wasAsked: wasAsked) }

    /// The drawings show each state without asking macOS.
    func show(isAllowed: Bool, wasAsked: Bool) {
        // Allowed, but this Kesit was started before that and doesn't see it.
        let needsRestart = isAllowed && !Permissions.screenRecording && self.isAllowed
        state.stringValue = isAllowed && !needsRestart ? "✓ " + L.welcomeAllowed : ""
        state.textColor = Tone.good
        allow.isHidden = isAllowed && !needsRestart
        allow.title = needsRestart ? L.relaunch : L.welcomeAllow
        hint.stringValue = wasAsked ? L.welcomePermissionAsked : L.welcomePermissionNo
        hint.isHidden = isAllowed
        for (action, field) in keys {
            let shortcut = HotKeys.shared.shortcut(for: action)
            field.stringValue = shortcut.map(HotKeys.display) ?? "–"
            field.setAccessibilityLabel(shortcut.map(HotKeys.spoken) ?? L.none)
            field.textColor = HotKeys.shared.clashes[action] == nil ? .labelColor : Tone.warning
        }
        let taken = keys.filter { HotKeys.shared.clashes[$0.action] != nil }.map(\.field.stringValue)
        shortcutsHint.stringValue = taken.isEmpty ? L.welcomeShortcutsDetail : L.welcomeClash(taken.joined(separator: " "))
        shortcutsHint.textColor = taken.isEmpty ? Tone.quiet : Tone.warning
        fitWindow()
    }

    func stopRecordingShortcut() {}

    /// The person turns the switch in System Settings while this stands beside it.
    override func viewDidMoveToWindow() {
        clock?.invalidate()
        clock = nil
        guard window != nil else { return }
        clock = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }

    private func look() {
        // On a busy Mac an answer takes longer than the two seconds to the next question.
        guard !isAllowed, wasAsked, !isLooking else { return }
        isLooking = true
        Task {
            isAllowed = await Permissions.newProcessIsAllowed()
            isLooking = false
            refresh()
            // The person is in System Settings then, and hears here that it has arrived.
            if isAllowed { Patience.say([L.welcomePermission, state.stringValue.isEmpty ? allow.title : L.welcomeAllowed]) }
        }
    }

    // MARK: What it does

    @objc private func ask() {
        if isAllowed, !Permissions.screenRecording { return Permissions.relaunch() }
        // macOS asks only once; after that its own page is the way.
        if !Permissions.ask() { NSWorkspace.shared.open(Permissions.settingsPage) }
        wasAsked = true
        refresh()
    }

    @objc private func openSettings() {
        HotKeys.shared.askParent?("ayarlar")
        window?.performClose(nil)
    }

    @objc private func finish() { window?.performClose(nil) }

    /// However the window is closed: what the person ticked counts, and it doesn't come again.
    func willClose() {
        clock?.invalidate()
        AppSettings.decideAboutLogin(login.state == .on)
    }

    // MARK: Pieces

    private static func title(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private static func text(_ text: String, size: CGFloat, width: CGFloat = width) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size)
        label.textColor = Tone.quiet
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        return label
    }

    private static func line() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: width).isActive = true
        return line
    }

    private static func space() -> NSView {
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        return space
    }

    private static func row(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let row = NSStackView(views: views)
        row.spacing = spacing
        return row
    }

    private static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let column = NSStackView(views: views)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = spacing
        return column
    }
}
