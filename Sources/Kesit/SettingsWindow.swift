import AppKit
import Carbon.HIToolbox
import KesitCore
import KesitLook

/// A plain window, whose process becomes the active app with it. A panel that leaves the other app active would spare the
/// way to the front, and once this was one; but macOS then gave the front back to that app 0.4 seconds after every click, and the
/// window went under again before the person could close it.
private final class KeyedWindow: NSWindow {
    /// A menu bar app shows no menus, and its windows have to look for their keys themselves.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        super.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true
    }
}

/// What stands in a window of Kesit's own.
@MainActor
protocol OwnWindowContent: NSView {
    func refresh()
    func stopRecordingShortcut()
    func willClose()
}

extension OwnWindowContent {
    /// As tall as what stands in it now, its title bar where it is. By itself a window grows with a new line but keeps the
    /// room when the line has gone.
    func fitWindow() {
        guard let window, window.contentView === self else { return }
        layoutSubtreeIfNeeded()
        let size = fittingSize
        guard size != frame.size else { return }
        let corner = CGPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(size)
        window.setFrameTopLeftPoint(corner)
    }
}

/// The Settings window, or the welcome, in plain AppKit. It runs in a process of its own that ends with it
/// (WindowProcess.swift).
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var content: (any OwnWindowContent)? { window?.contentView as? any OwnWindowContent }
    private let kind: OwnWindow
    var onClose: (() -> Void)?

    init(_ kind: OwnWindow = .settings) { self.kind = kind }

    /// Puts it in front of everything, each time it is asked for. macOS lets this process be the active one because the app
    /// that started it, which the person has just clicked, gives way to it.
    func show() {
        let window = window ?? make()
        window.orderFrontRegardless()
        if let parent = NSRunningApplication(processIdentifier: getppid()) { NSRunningApplication.current.activate(from: parent) } else { NSApp.activate() }
        window.makeKeyAndOrderFront(nil)
    }

    /// The window, not shown yet.
    func make() -> NSWindow {
        let window = KeyedWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = kind == .settings ? L.settingsTitle : L.appName
        window.isReleasedWhenClosed = false
        // It comes to the space the person is in, also over an app in full screen, instead of taking them to its own.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentView = kind == .settings ? SettingsView() : WelcomeView()
        window.setContentSize(window.contentView?.fittingSize ?? .zero)
        window.center()
        self.window = window
        NSApp.mainMenu = Self.keys()
        return window
    }

    /// A menu bar app shows no menus, but without them ⌘W, ⌘C and ⌘V do nothing in its windows.
    private static func keys() -> NSMenu {
        let bar = NSMenu(), item = NSMenuItem(), menu = NSMenu()
        for (title, action, key) in [(L.close, #selector(NSWindow.performClose(_:)), "w"), (L.cut, #selector(NSText.cut(_:)), "x"), (L.copy, #selector(NSText.copy(_:)), "c"),
                                     (L.paste, #selector(NSText.paste(_:)), "v"), (L.selectAll, #selector(NSText.selectAll(_:)), "a"), (L.undo, Selector(("undo:")), "z")] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        item.submenu = menu
        bar.addItem(item)
        return bar
    }

    var hasKeyboard: Bool { window?.isKeyWindow == true }
    /// As a click on the red button does it.
    func close() { window?.performClose(nil) }
    func refresh() { content?.refresh() }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    /// While a field waits for new keys all shortcuts are quiet. Whoever goes to another app means to use them again.
    func windowDidResignKey(_ notification: Notification) { content?.stopRecordingShortcut() }

    func windowWillClose(_ notification: Notification) {
        content?.stopRecordingShortcut()
        content?.willClose()
        window = nil
        onClose?()
    }
}

final class SettingsView: NSView, NSTextFieldDelegate, OwnWindowContent {
    func willClose() {}

    private let folderLabel = NSTextField(labelWithString: "")
    private let prefix = NSTextField(string: "")
    private let prefixNote = NSTextField(labelWithString: "")
    private let permissionLabel = NSTextField(labelWithString: "")
    private let permissionButton = NSButton(title: L.grant, target: nil, action: nil)
    private let soundNote = SettingsView.note(L.microphoneDenied)
    private var soundRow: NSGridRow?
    private let result = NSPopUpButton()
    private let sound = NSPopUpButton()
    private let preview = NSPopUpButton()
    private let magnifier = NSButton(checkboxWithTitle: L.magnifierShows, target: nil, action: nil)
    private let login = NSButton(checkboxWithTitle: L.launchAtLogin, target: nil, action: nil)
    private var fields: [ShortcutField] = []

    init() {
        super.init(frame: .zero)
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        let change = NSButton(title: L.change, target: self, action: #selector(changeFolder))
        permissionButton.target = self
        permissionButton.action = #selector(grant)
        result.addItems(withTitles: [L.resultBoth, L.resultCopy, L.resultSave])
        result.target = self
        result.action = #selector(resultChanged)
        sound.addItems(withTitles: [L.soundOff, L.soundSystem, L.soundMicrophone])
        sound.target = self
        sound.action = #selector(soundChanged)
        preview.addItems(withTitles: AppSettings.previewChoices.map(L.seconds))
        preview.target = self
        preview.action = #selector(previewChanged)
        // Beside its title on the screen; VoiceOver comes to it alone.
        for (button, name) in [(result, L.fullAndWindow), (sound, L.videoSound), (preview, L.previewStays)] { button.setAccessibilityLabel(name) }
        login.target = self
        login.action = #selector(loginChanged)
        magnifier.target = self
        magnifier.action = #selector(magnifierChanged)
        magnifier.setAccessibilityLabel("\(L.magnifier): \(L.magnifierShows)")
        magnifier.setAccessibilityHelp(L.magnifierHelp)

        let grid = NSGridView()
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        func row(_ title: String, _ views: NSView...) {
            let line = NSStackView(views: views)
            line.spacing = 8
            grid.addRow(with: [NSTextField(labelWithString: title + ":"), line])
        }
        row(L.folder, folderLabel, change)
        prefix.delegate = self
        prefix.widthAnchor.constraint(equalToConstant: 130).isActive = true
        prefix.setAccessibilityLabel(L.fileName)
        prefixNote.textColor = Tone.quiet
        row(L.fileName, prefix, prefixNote)
        row(L.magnifier, magnifier)
        // VoiceOver has these words as the switch's own help.
        let help = Self.note(L.magnifierHelp)
        help.setAccessibilityElement(false)
        help.cell?.setAccessibilityElement(false)
        grid.addRow(with: [NSGridCell.emptyContentView, help]).topPadding = -6
        row(L.fullAndWindow, result)
        row(L.previewStays, preview)
        row(L.videoSound, sound)
        soundRow = grid.addRow(with: [NSGridCell.emptyContentView, soundNote])
        row(L.startup, login)
        row(L.permission, permissionLabel, permissionButton)
        let line = NSBox()
        line.boxType = .separator
        let lineRow = grid.addRow(with: [line])
        lineRow.mergeCells(in: NSRange(location: 0, length: 2))
        lineRow.topPadding = 4
        lineRow.bottomPadding = 4
        for action in Action.groups.joined() {
            let field = ShortcutField(action: action) { [weak self] in self?.refresh() }
            fields.append(field)
            let stack = NSStackView(views: [field, field.note])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 3
            grid.addRow(with: [NSTextField(labelWithString: action.name + ":"), stack])
        }
        grid.addRow(with: [NSGridCell.emptyContentView, Self.note(L.shortcutsHelp)])
        grid.addRow(with: [NSGridCell.emptyContentView, about()]).topPadding = 6
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        lineRow.rowAlignment = .none
        lineRow.cell(at: 0).xPlacement = .fill

        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    /// Which Kesit this is, with the way to its source. A click opens the browser; Kesit itself never goes online.
    private func about() -> NSView {
        let words = L.about(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        let link = NSButton(title: words.link, target: self, action: #selector(openSource))
        link.isBordered = false
        link.attributedTitle = NSAttributedString(string: words.link, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Tone.link, .underlineStyle: NSUnderlineStyle.single.rawValue])
        link.setAccessibilityRole(.link)
        link.toolTip = Links.source.absoluteString
        let line = NSStackView(views: [Self.note(words.words), link])
        line.spacing = 1
        line.alignment = .firstBaseline
        return line
    }

    @objc private func openSource() { NSWorkspace.shared.open(Links.source) }

    static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = Tone.quiet
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 310
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 310).isActive = true
        return label
    }

    func refresh() {
        folderLabel.stringValue = (AppSettings.folder.path as NSString).abbreviatingWithTildeInPath
        folderLabel.toolTip = AppSettings.folder.path
        // Not while it is being typed in.
        if prefix.currentEditor() == nil { prefix.stringValue = AppSettings.filePrefix }
        prefixNote.stringValue = L.fileNameRest
        result.selectItem(at: AppSettings.Result.allCases.firstIndex(of: AppSettings.fullScreenResult) ?? 0)
        sound.selectItem(at: AppSettings.Sound.allCases.firstIndex(of: AppSettings.sound) ?? 0)
        preview.selectItem(at: AppSettings.previewChoices.firstIndex(of: AppSettings.previewSeconds) ?? 0)
        soundRow?.isHidden = !(AppSettings.sound == .microphone && Recorder.microphoneDenied)
        login.state = AppSettings.launchesAtLogin ? .on : .off
        magnifier.state = AppSettings.magnifier ? .on : .off
        let allowed = Permissions.screenRecording
        permissionLabel.stringValue = allowed ? L.permissionOn : L.permissionOff
        permissionLabel.textColor = allowed ? .labelColor : Tone.warning
        permissionButton.isHidden = allowed
        fields.forEach { $0.refresh() }
        fitWindow()
    }

    func stopRecordingShortcut() { fields.forEach { $0.stop() } }

    /// Kept as it is typed: closing the window needs no further step.
    func controlTextDidChange(_ notification: Notification) { AppSettings.filePrefix = FileNaming.usable(prefix.stringValue) }
    func controlTextDidEndEditing(_ notification: Notification) { prefix.stringValue = AppSettings.filePrefix }

    @objc private func changeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L.choose
        panel.directoryURL = AppSettings.folder
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            AppSettings.folder = url
            self?.refresh()
        }
    }

    @objc private func resultChanged() { AppSettings.fullScreenResult = AppSettings.Result.allCases[result.indexOfSelectedItem] }

    @objc private func magnifierChanged() { AppSettings.magnifier = magnifier.state == .on }

    @objc private func previewChanged() { AppSettings.previewSeconds = AppSettings.previewChoices[preview.indexOfSelectedItem] }

    @objc private func soundChanged() {
        AppSettings.sound = AppSettings.Sound.allCases[sound.indexOfSelectedItem]
        refresh()
        guard AppSettings.sound == .microphone else { return }
        Task {
            _ = await Recorder.requestMicrophone()
            refresh()
        }
    }

    @objc private func loginChanged() {
        AppSettings.launchesAtLogin = login.state == .on
        refresh()
    }

    @objc private func grant() { _ = Permissions.requireScreenRecording() }
}

/// A shortcut: click, then press the new keys; ⌫ clears, ⎋ leaves it as it was. Trouble with it is said below it.
final class ShortcutField: NSButton {
    let shortcutAction: Action
    let note = SettingsView.note("")
    private let onChange: () -> Void
    private var monitor: Any?
    /// The person has just finished with it here: the next refresh, which knows of trouble with the new keys, says how it is now.
    private var isNew = false
    /// The checks make no sound.
    static var beep: () -> Void = { NSSound.beep() }

    init(action: Action, onChange: @escaping () -> Void) {
        shortcutAction = action
        self.onChange = onChange
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        self.action = #selector(clicked)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        guard monitor == nil else { return }
        let shortcut = HotKeys.shared.shortcut(for: shortcutAction), clash = HotKeys.shared.clashes[shortcutAction]
        title = shortcut.map(HotKeys.display) ?? L.none
        show(clash)
        // What VoiceOver reads on it: what it is for, its keys in words and the trouble that is written below.
        let words = ["\(shortcutAction.name): \(shortcut.map(HotKeys.spoken) ?? L.none)", clash.map(Self.trouble)].compactMap { $0 }
        setAccessibilityLabel(words.joined(separator: ". "))
        guard isNew else { return }
        isNew = false
        // Two rows with the same keys: the trouble may be written below the other one.
        let twin = clash == nil && shortcut != nil && Action.allCases.contains { $0 != shortcutAction && HotKeys.shared.clashes[$0] == .here && HotKeys.shared.shortcut(for: $0) == shortcut }
        Patience.say(words + [twin ? L.takenHere : nil])
    }

    func show(_ clash: HotKeys.Clash?) { write(clash.map(Self.trouble)) }

    private static func trouble(_ clash: HotKeys.Clash) -> String {
        switch clash {
        case .otherApp: L.takenByApp
        case .system: L.takenBySystem
        case .here: L.takenHere
        }
    }

    private func write(_ trouble: String?) {
        note.isHidden = trouble == nil
        note.stringValue = trouble.map { "⚠︎ " + $0 } ?? ""
        note.textColor = Tone.warning
    }

    /// Field, its column, the grid.
    private var settings: SettingsView? { superview?.superview?.superview as? SettingsView }

    @objc private func clicked() {
        guard monitor == nil else { return finish() }
        settings?.stopRecordingShortcut()
        title = L.pressKeys
        write(nil)
        settings?.fitWindow()
        setAccessibilityLabel("\(shortcutAction.name): \(L.pressKeys)")
        Patience.say([L.pressKeysSpoken])
        HotKeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.pressed(event)
            return nil
        }
    }

    func pressed(_ event: NSEvent) {
        // A space held a moment too long on the field starts it, and its repeats are no new keys.
        guard !event.isARepeat else { return }
        let modifiers = HotKeys.carbonModifiers(event.modifierFlags)
        switch Int(event.keyCode) {
        case kVK_Escape where modifiers == 0: finish()
        case kVK_Delete where modifiers == 0, kVK_ForwardDelete where modifiers == 0:
            HotKeys.shared.setShortcut(nil, for: shortcutAction)
            finish()
        default:
            let candidate = Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers)
            guard candidate.isValid else {
                Self.beep()
                write(L.needsModifier)
                settings?.fitWindow()
                return Patience.say([L.needsModifierSpoken])
            }
            HotKeys.shared.setShortcut(candidate, for: shortcutAction)
            finish()
        }
    }

    /// The person is done here. The menu bar app answers with the clashes of the new keys, and that refresh says them.
    private func finish() {
        stop()
        isNew = true
    }

    /// Also when they go elsewhere, and then there is nothing to say.
    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        HotKeys.shared.registerAll()
        onChange()
    }
}
