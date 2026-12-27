import AppKit
import CoreVideo
import IOSurface
import KesitCore
@preconcurrency import ScreenCaptureKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    /// The screen the pointer is on.
    static var underPointer: NSScreen? {
        let point = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(point, $0.frame, false) } ?? main ?? screens.first
    }

    /// A screen rectangle (AppKit's, from the main display's bottom left) in this screen's own points.
    func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
}

extension ScreenLayout {
    @MainActor static var now: ScreenLayout { ScreenLayout(NSScreen.screens.map { Display(id: $0.displayID, frame: $0.frame, scale: $0.backingScaleFactor) }) }
}

/// Tells when a display came, went, moved or changed its density, and only then. macOS sends the same notice when the Dock
/// changes its size or an HDR display its brightness range, and each one used to close an open selection.
@MainActor
final class LayoutWatch {
    private var layout = ScreenLayout.now
    private var observer: NSObjectProtocol?

    init(_ onChange: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let now = ScreenLayout.now
                guard let self, now != self.layout else { return }
                self.layout = now
                onChange()
            }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

/// A captured screen, in the memory ScreenCaptureKit wrote it to. The overlay shows that memory itself: a CGImage would
/// be copied for the window server (60 MB for a 5K display), and Core Animation keeps such copies after the window closes.
struct FrozenScreen {
    let buffer: CVPixelBuffer
    var width: Int { CVPixelBufferGetWidth(buffer) }
    var height: Int { CVPixelBufferGetHeight(buffer) }

    static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// What a layer can show.
    var surface: IOSurface? {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return nil }
        if let tag = Self.space.copyPropertyList() { IOSurfaceSetValue(surface, kIOSurfaceColorSpace, tag) }
        return unsafeBitCast(surface, to: IOSurface.self)
    }

    /// A copy of part of it, in whole pixels from the top left.
    func crop(_ rect: CGRect) -> CGImage? {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        return Bitmap.crop(base: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), width: width, height: height, space: Self.space, to: rect)
    }

    /// Writes part of it to a pipe, row after row without the padding. False if the reader went away.
    @discardableResult
    func send(_ rect: CGRect, to descriptor: Int32) -> Bool {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isNull, !area.isEmpty, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer), length = Int(area.width) * 4
        for row in 0..<Int(area.height) {
            let start = base + (Int(area.minY) + row) * rowBytes + Int(area.minX) * 4
            var sent = 0
            while sent < length {
                let wrote = write(descriptor, start + sent, length - sent)
                if wrote < 0, errno == EINTR { continue }
                guard wrote > 0 else { return false }
                sent += wrote
            }
        }
        return true
    }

    var image: CGImage? { crop(CGRect(x: 0, y: 0, width: width, height: height)) }
}

/// Pictures of displays and windows, from ScreenCaptureKit, at the display's own pixels.
@MainActor
final class CaptureEngine {
    enum Failure: Error { case noDisplay, noWindow, noPicture }

    struct Shot {
        let picture: FrozenScreen
        /// Pixels per point.
        let scale: CGFloat
    }

    /// The test runs capture only these windows, which the app draws itself: that needs no permission and never sees the
    /// person's screen.
    private(set) var testWindows: [SCWindow]?
    var isTesting = false
    /// For the check with the permission: only what Kesit shows, never the person's screen.
    var capturesOnlySelf = false

    /// Listing displays takes as long as a capture does, so the list is kept until the displays change.
    private var displays: [CGDirectDisplayID: SCDisplay] = [:]
    private var ownApp: SCRunningApplication?
    var leavesOutOwnWindows: Bool { ownApp != nil }
    private var layout: LayoutWatch?

    init() { layout = LayoutWatch { [weak self] in self?.forgetDisplays() } }

    /// After sleep the list can be void although every display stands where it stood.
    func forgetDisplays() { displays = [:] }

    /// Goes through a first capture ahead of the person's: it took half a second where the ones after it take 50 ms. It is
    /// a capture of Kesit's own windows, of which there are none, so nothing of the screen is seen. Without the
    /// permission it would make macOS ask for it.
    func prepare() async {
        guard Permissions.screenRecording, displays.isEmpty, (try? await content()) != nil, let screen = NSScreen.underPointer,
              let display = displays[screen.displayID], let ownApp else { return }
        let configuration = Self.configuration()
        configuration.width = Int((screen.frame.width * screen.backingScaleFactor).rounded())
        configuration.height = Int((screen.frame.height * screen.backingScaleFactor).rounded())
        guard let blank = try? await freeze(SCContentFilter(display: display, including: [ownApp], exceptingWindows: []), configuration) else { return }
        SelectionOverlay.warmUp(with: blank, scale: screen.backingScaleFactor)
        Memory.releaseSoon()
    }

    /// For the test runs. macOS lists its wallpaper and menu bar among an app's own windows; these are left out.
    func limit(to windows: [NSWindow]) async throws {
        isTesting = true
        // A window that isn't on screen yet has the number -1.
        let ids = Set(windows.compactMap { CGWindowID(exactly: $0.windowNumber) })
        testWindows = try await content().windows.filter { ids.contains($0.windowID) }
    }

    /// Lists the displays anew.
    func list() async throws { _ = try await content() }

    private func content() async throws -> SCShareableContent {
        // macOS lists an app only while it has a window, and a menu bar app has none. A clear point far off every screen
        // is enough to be listed once; what is found then stays good for as long as the app runs.
        let witness = ownApp == nil && !isTesting ? Self.windowOffScreen() : nil
        defer { witness?.close() }
        let content = isTesting
            ? try await SCShareableContent.currentProcess
            : try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        displays = Dictionary(content.displays.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
        if let me = content.applications.first(where: { $0.processID == ProcessInfo.processInfo.processIdentifier }) { ownApp = me }
        return content
    }

    private static func windowOffScreen() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.orderFrontRegardless()
        return window
    }

    // MARK: Displays

    /// What to capture of a display: everything but the app's own windows (its menu, preview and recording frame).
    func filter(for displayID: CGDirectDisplayID) async throws -> SCContentFilter {
        if displays[displayID] == nil { _ = try await content() }
        guard let display = displays[displayID] else { throw Failure.noDisplay }
        if isTesting { return SCContentFilter(display: display, including: testWindows ?? []) }
        if capturesOnlySelf {
            guard let ownApp else { throw Failure.noDisplay }
            return SCContentFilter(display: display, including: [ownApp], exceptingWindows: [])
        }
        if let ownApp { return SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: []) }
        return SCContentFilter(display: display, excludingWindows: [])
    }

    func shoot(_ screen: NSScreen) async throws -> FrozenScreen {
        var timing = SelectionTiming()
        return try await shoot(screen, timing: &timing)
    }

    /// `timing` gets the steps from asking for the picture to having it here.
    func shoot(_ screen: NSScreen, timing: inout SelectionTiming) async throws -> FrozenScreen {
        let id = screen.displayID, size = screen.frame.size, scale = screen.backingScaleFactor
        let configuration = Self.configuration()
        configuration.width = Int((size.width * scale).rounded())
        configuration.height = Int((size.height * scale).rounded())
        timing.hasListed = displays[id] == nil
        do {
            return try await freeze(try await filter(for: id), configuration, timing: &timing)
        } catch {
            // The kept list can be out of date after sleep or a cable change: list again, once.
            displays = [:]
            timing.hasListed = true
            return try await freeze(try await filter(for: id), configuration, timing: &timing)
        }
    }

    private func freeze(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> FrozenScreen {
        var timing = SelectionTiming()
        return try await freeze(filter, configuration, timing: &timing)
    }

    private func freeze(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration, timing: inout SelectionTiming) async throws -> FrozenScreen {
        timing.end(.ask)
        let arrival = try await Self.picture(of: filter, configuration)
        timing.end(.picture, at: arrival.moment)
        timing.end(.back)
        return arrival.screen
    }

    private struct Arrival: @unchecked Sendable {
        let screen: FrozenScreen
        let moment: ContinuousClock.Instant
    }

    /// Not on the main actor: macOS calls back on a thread of its own, and the moment it does so is what is measured.
    private nonisolated static func picture(of filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> Arrival {
        try await withCheckedThrowingContinuation { done in
            SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: configuration) { sample, error in
                let moment = ContinuousClock.now
                guard let buffer = sample?.imageBuffer else { return done.resume(throwing: error ?? Failure.noPicture) }
                done.resume(returning: Arrival(screen: FrozenScreen(buffer: buffer), moment: moment))
            }
        }
    }

    /// sRGB on every display: the numbers in the file are the ones on the web page or in the design, and programs that
    /// ignore color profiles show it right.
    private static func configuration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.captureResolution = .best
        configuration.showsCursor = false
        return configuration
    }

    // MARK: Windows

    /// One window by itself, whole even where others cover it, with clear corners and without its shadow.
    func shoot(window id: CGWindowID) async throws -> Shot {
        guard let window = try await content().windows.first(where: { $0.windowID == id }) else { throw Failure.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = Self.configuration()
        configuration.width = max(1, Int((filter.contentRect.width * scale).rounded()))
        configuration.height = max(1, Int((filter.contentRect.height * scale).rounded()))
        configuration.ignoreShadowsSingleWindow = true
        return Shot(picture: try await freeze(filter, configuration), scale: scale)
    }
}

/// A window on screen, from CoreGraphics' window list, which needs no permission.
struct ListedWindow: Equatable, PickableWindow {
    let id: CGWindowID
    let appName: String
    /// What the window calls itself; often nothing.
    let title: String
    /// In AppKit's screen coordinates.
    let frame: CGRect

    /// The app and, for one of several, the window: "Safari: Garden plan".
    var name: String { title.isEmpty || title == appName ? appName : "\(appName): \(title.count > 48 ? title.prefix(47) + "…" : title[...])" }

    /// The self-test picks one of its own windows; nobody else can.
    @MainActor static var testWindow: CGWindowID?

    /// Ordinary windows on screen, front to back, without this app's own.
    @MainActor static func onScreen() -> [ListedWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  testWindow == nil ? (info[kCGWindowLayer as String] as? Int) == 0 && pid != ownPID : id == testWindow,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                  bounds.width >= 40, bounds.height >= 40 else { return nil }
            return ListedWindow(id: id, appName: info[kCGWindowOwnerName as String] as? String ?? "", title: info[kCGWindowName as String] as? String ?? "",
                                frame: CGRect(x: bounds.minX, y: mainHeight - bounds.maxY, width: bounds.width, height: bounds.height))
        }
    }
}
