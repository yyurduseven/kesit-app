import AppKit
import Carbon.HIToolbox
import KesitCore

/// What the menu and the shortcuts start.
enum Action: UInt32, CaseIterable {
    case areaCopy = 1, areaSave, fullScreen, window, videoArea, videoFull, text, film

    /// As the menu and Settings show them; the menu draws a line between the groups.
    static let groups: [[Action]] = [[.areaCopy, .areaSave, .fullScreen, .window], [.text], [.videoArea, .videoFull, .film]]

    /// These stop a running recording, whichever of them began it.
    var isVideo: Bool { [.videoArea, .videoFull, .film].contains(self) }

    /// The row of number keys with ⌥⌘, as other screenshot apps have it, so hands that know one find their way here:
    /// 5 copies an area, 6 takes the full screen, 7 saves an area, 8 a window, 9 and 0 record. 4, beside them, copies text.
    /// Films are made now and then: no key is taken from other apps for them until the person sets one.
    var defaultShortcut: Shortcut? {
        let key: Int
        switch self {
        case .film: return nil
        case .text: key = kVK_ANSI_4
        case .areaCopy: key = kVK_ANSI_5
        case .fullScreen: key = kVK_ANSI_6
        case .areaSave: key = kVK_ANSI_7
        case .window: key = kVK_ANSI_8
        case .videoFull: key = kVK_ANSI_9
        case .videoArea: key = kVK_ANSI_0
        }
        return Shortcut(keyCode: UInt32(key), modifiers: Shortcut.option | Shortcut.command)
    }

    var title: String {
        switch self {
        case .areaCopy: L.areaCopy
        case .areaSave: L.areaSave
        case .fullScreen: L.fullScreen
        case .window: L.window
        case .videoArea: L.videoArea
        case .videoFull: L.videoFull
        case .text: L.text
        case .film: L.film
        }
    }

    /// As a name, where no menu follows: without the "…".
    var name: String { title.replacingOccurrences(of: "…", with: "") }
}

/// The app's global shortcuts, registered with Carbon's `RegisterEventHotKey`: public, and it needs no Accessibility
/// permission. They are registered as exclusive: a press comes to Kesit alone, even if another app listens for the same key.
@MainActor
final class HotKeys {
    enum Clash: String { case otherApp, system, here }

    static let shared = HotKeys()
    /// Gets the action and how many milliseconds the key press was on its way.
    private var handler: ((Action, Double) -> Void)?
    private var references: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var escape: EventHotKeyRef?
    private var onEscape: (() -> Void)?
    /// Shortcuts that don't work, or that another app has too, and why.
    var clashes: [Action: Clash] = [:]
    /// In the Settings process, which registers nothing itself: tells the menu bar app to be quiet or to register anew.
    var askParent: ((String) -> Void)?

    private static let signature = OSType(0x4B455349)  // 'KESI'
    private static let escapeID: UInt32 = 100

    func shortcut(for action: Action) -> Shortcut? {
        switch AppSettings.storedShortcut(String(action.rawValue)) {
        case .some(let chosen): chosen
        case .none: action.defaultShortcut
        }
    }

    func setShortcut(_ shortcut: Shortcut?, for action: Action) {
        AppSettings.storeShortcut(shortcut, String(action.rawValue))
        registerAll()
    }

    func start(_ handler: @escaping (Action, Double) -> Void) {
        self.handler = handler
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let way = event.map { max(0, GetCurrentEventTime() - GetEventTime($0)) * 1000 } ?? 0, isDown = event.map(GetEventKind) == UInt32(kEventHotKeyPressed)
            // Carbon calls on the main thread.
            MainActor.assumeIsolated {
                if id.id == HotKeys.escapeID {
                    HotKeys.shared.escape(isDown: isDown)
                } else if isDown, let action = Action(rawValue: id.id) {
                    HotKeys.shared.handler?(action, way)
                }
            }
            return noErr
        }, types.count, types, nil, &eventHandler)
        registerAll()
    }

    /// While the Settings window records a shortcut, the old ones stay quiet.
    func suspend() {
        askParent?("sustur")
        references.forEach { UnregisterEventHotKey($0) }
        references = []
    }

    func registerAll() {
        if let askParent {
            AppSettings.reread()
            askParent("yenile")
            return
        }
        // Not started (a measuring run): it must not take the keys from the Kesit in use.
        guard handler != nil else { return }
        suspend()
        clashes = [:]
        let systemKeys = Self.systemShortcuts()
        var used: Set<Shortcut> = []
        for action in Action.allCases {
            guard let shortcut = shortcut(for: action) else { continue }
            guard used.insert(shortcut).inserted else {
                clashes[action] = .here
                continue
            }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(),
                                             OptionBits(kEventHotKeyExclusive), &reference)
            if status == noErr, let reference {
                references.append(reference)
                if systemKeys.contains(shortcut) { clashes[action] = .system }
            } else {
                clashes[action] = .otherApp
                Log.app.error("Shortcut \(shortcut.display(), privacy: .public) is taken (\(status))")
            }
        }
    }

    /// Escape, only while something is being selected: it works even if another app keeps the keyboard.
    func listenForEscape(_ handler: (() -> Void)?) {
        onEscape = handler
        if handler != nil, escape == nil {
            RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: Self.signature, id: Self.escapeID),
                                GetApplicationEventTarget(), 0, &escape)
        } else if handler == nil, !escapeIsDown { letEscapeGo() }
    }

    /// Held down, Escape is Kesit's until it comes up: its repeats would go to the app in front, and could close what is there.
    private var escapeIsDown = false

    private func escape(isDown: Bool) {
        escapeIsDown = isDown
        if isDown { onEscape?() } else if onEscape == nil { letEscapeGo() }
    }

    private func letEscapeGo() {
        if let escape { UnregisterEventHotKey(escape) }
        escape = nil
    }

    /// The shortcuts turned on in System Settings → Keyboard → Keyboard Shortcuts; macOS acts on these first.
    private static func systemShortcuts() -> Set<Shortcut> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled] as? Bool == true, let code = entry[kHISymbolicHotKeyCode] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers] as? Int, code != 0xFFFF else { return nil }
            return Shortcut(keyCode: UInt32(truncatingIfNeeded: code), modifiers: UInt32(truncatingIfNeeded: modifiers) & 0xFF00)
        })
    }

    // MARK: Names

    /// The shortcut as text, with the letters of the keyboard layout in use. A Turkish keyboard has an I and an İ, whatever
    /// language Kesit speaks.
    static func display(_ shortcut: Shortcut) -> String { shortcut.display(keyName: keyName(shortcut)) }

    /// In words, for VoiceOver.
    static func spoken(_ shortcut: Shortcut) -> String { shortcut.spoken(keyName: keyName(shortcut)) }

    private static func keyName(_ shortcut: Shortcut) -> String? {
        character(for: shortcut.keyCode)?.uppercased(with: Locale(identifier: hasTurkishKeyboard ? "tr" : "en"))
    }

    private static var hasTurkishKeyboard: Bool {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return false }
        return (Unmanaged<CFArray>.fromOpaque(property).takeUnretainedValue() as? [String])?.first == "tr"
    }

    static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        var dead: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) {
            UCKeyTranslate($0, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length)
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0.isPunctuation || $0.isSymbol } ? text : nil
    }

    /// The menu item form of a shortcut, so the menu shows it at the right.
    static func keyEquivalent(_ shortcut: Shortcut) -> (String, NSEvent.ModifierFlags)? {
        guard let key = shortcut.menuKey ?? character(for: shortcut.keyCode)?.lowercased(), key.count == 1 else { return nil }
        var flags: NSEvent.ModifierFlags = []
        if shortcut.modifiers & Shortcut.command != 0 { flags.insert(.command) }
        if shortcut.modifiers & Shortcut.option != 0 { flags.insert(.option) }
        if shortcut.modifiers & Shortcut.control != 0 { flags.insert(.control) }
        if shortcut.modifiers & Shortcut.shift != 0 { flags.insert(.shift) }
        return (key, flags)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= Shortcut.command }
        if flags.contains(.option) { modifiers |= Shortcut.option }
        if flags.contains(.control) { modifiers |= Shortcut.control }
        if flags.contains(.shift) { modifiers |= Shortcut.shift }
        return modifiers
    }
}
