import AppKit
import KesitLook
import SwiftUI
import Testing
@testable import KesitFilm

/// The editor without a mouse and without eyes: keys, names, and colors that can be told apart.
@MainActor
@Suite(.serialized) struct AccessTests {
    /// Remembers nothing, or each test would begin with the look another one left.
    private final class NoDefaults: UserDefaults {
        override func data(forKey name: String) -> Data? { nil }
        override func set(_ value: Any?, forKey name: String) {}
    }

    /// Eight seconds with two zooms, from 1 to 3 and from 5 to 7.
    private func model() async throws -> FilmModel {
        let project = FilmProject(folder: FileManager.default.temporaryDirectory.appendingPathComponent("KesitErisim-\(UUID().uuidString).kesitfilm", isDirectory: true))
        _ = try await MadeUp.record(project, seconds: 8, size: CGSize(width: 160, height: 100), scale: 1)
        let model = try await FilmModel(project: project, defaults: NoDefaults())
        model.change("sinama") { $0.zooms = [Zoom(start: 1, end: 3), Zoom(start: 5, end: 7)] }
        return model
    }

    private func remove(_ model: FilmModel) { try? FileManager.default.removeItem(at: model.project.folder) }

    @discardableResult
    private func press(_ code: UInt16, _ model: FilmModel) throws -> Bool { try press(code, [], model) }

    @discardableResult
    private func press(_ code: UInt16, _ held: NSEvent.ModifierFlags, _ model: FilmModel) throws -> Bool {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: held, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        return EditorKeys.press(event, in: model)
    }

    private let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126

    @Test func theKeysReachEveryPartAndComeAround() async throws {
        let model = try await model()
        defer { remove(model) }
        var seen: [TimelinePart] = []
        for _ in model.parts {
            seen.append(model.chosen)
            try press(down, model)
        }
        #expect(seen == model.parts && seen.count == 9 && model.chosen == .playhead && model.showsChosen)
        try press(up, model)
        #expect(model.chosen == .trimEnd && model.selected == nil)
        // Letting go: the arrows step through the pictures again.
        #expect(try press(53, model) && model.chosen == .playhead && !model.showsChosen)
        #expect(try !press(53, model))
        // Shortcuts of the menus are left alone.
        #expect(try !press(right, .command, model))
    }

    @Test func theArrowsMoveWhatIsChosen() async throws {
        let model = try await model(), first = model.edit.zooms[0].id, second = model.edit.zooms[1].id
        defer { remove(model) }
        func close(_ one: Double, _ other: Double) -> Bool { abs(one - other) < 0.001 }
        model.seek(to: 4)
        try press(right, model)
        #expect(close(model.time, 4 + 1 / 60))
        try press(left, .shift, model)
        #expect(close(model.time, 3 + 1 / 60))
        // The whole zoom keeps its length and stops at its neighbor.
        model.choose(.zoom(first))
        #expect(model.selected == first)
        try press(right, model)
        #expect(close(model.edit.zooms[0].start, 1.1) && close(model.edit.zooms[0].end, 3.1))
        for _ in 0..<5 { try press(right, .shift, model) }
        #expect(close(model.edit.zooms[0].end, 5) && close(model.edit.zooms[0].start, 3))
        // All of that was one hold of the key, so one step back.
        model.undo()
        #expect(model.edit.zooms[0].start == 1)
        // Its ends, and the picture there.
        model.choose(.zoomEnd(second))
        try press(left, model)
        #expect(close(model.edit.zooms[1].end, 6.9) && model.edit.zooms[1].start == 5 && close(model.time, 6.9))
        model.choose(.zoomStart(second))
        try press(left, model)
        #expect(close(model.edit.zooms[1].start, 4.9))
        // The film's ends.
        model.choose(.trimStart)
        try press(right, .shift, model)
        #expect(close(model.kept.lowerBound, 1) && close(model.time, 1) && model.selected == nil)
        model.choose(.trimEnd)
        try press(left, model)
        #expect(close(model.kept.upperBound, model.duration - 0.1))
        // Gone with its zoom.
        model.choose(.zoomStart(second))
        try press(51, model)
        #expect(model.edit.zooms.count == 1 && model.chosen == .playhead && model.selected == nil)
    }

    @Test func aZoomLooksElsewhereWithoutAClick() async throws {
        let model = try await model(), zoom = model.edit.zooms[0].id
        defer { remove(model) }
        #expect(try !press(right, .option, model))
        model.choose(.zoom(zoom))
        let from = model.track.position(at: 2) ?? CGPoint(x: 0.5, y: 0.5)
        try press(right, .option, model)
        try press(down, [.option, .shift], model)
        let now = try #require(model.selectedZoom)
        #expect(abs(now.x! - from.x - 0.02) < 0.001 && abs(now.y! - from.y - 0.1) < 0.001 && now.start == 1)
    }

    /// Space on a button that Tab has reached presses the button; it once played the film whatever had been chosen.
    @Test func aControlChosenWithTabKeepsItsKeys() async throws {
        _ = NSApplication.shared
        let model = try await model()
        defer { remove(model) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: .borderless, backing: .buffered, defer: true), view = NSView(frame: window.frame)
        window.isReleasedWhenClosed = false
        let timeline = TimelineView(model: model), other = Focusable(frame: .zero), field = NSTextView(frame: .zero)
        [timeline, other, field].forEach(view.addSubview)
        window.contentView = view
        #expect(window.firstResponder === timeline || window.makeFirstResponder(timeline))
        #expect(EditorKeys.areOurs(in: window, navigates: true) && EditorKeys.areOurs(in: window, navigates: false))
        window.makeFirstResponder(other)
        #expect(!EditorKeys.areOurs(in: window, navigates: true) && EditorKeys.areOurs(in: window, navigates: false))
        window.makeFirstResponder(field)
        #expect(!EditorKeys.areOurs(in: window, navigates: false))
        window.makeFirstResponder(nil)
        #expect(EditorKeys.areOurs(in: window, navigates: true))
    }

    private final class Focusable: NSView { override var acceptsFirstResponder: Bool { true } }

    // MARK: VoiceOver

    @Test func theTimelineIsReadAndMovedPartByPart() async throws {
        let model = try await model()
        defer { remove(model) }
        let view = TimelineView(model: model)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: TimelineView.height)
        let parts = try #require(view.accessibilityChildren() as? [PartElement])
        #expect(parts.map { $0.accessibilityLabel() } == [T.playhead, T.filmStart, T.zoomName(1), T.zoomStart(1), T.zoomEnd(1), T.zoomName(2), T.zoomStart(2), T.zoomEnd(2), T.filmEnd])
        for (part, element) in zip(model.parts, parts) {
            #expect(element.accessibilityRole() == .slider && element.accessibilityValueDescription()?.isEmpty == false)
            let value = try #require(element.accessibilityValue() as? Double), low = try #require(element.accessibilityMinValue() as? Double), high = try #require(element.accessibilityMaxValue() as? Double)
            #expect(low <= value && value <= high, "\(part): \(low) \(value) \(high)")
            let place = view.frame(of: part)
            #expect(place.width >= 6 && place.height >= 24 && view.bounds.insetBy(dx: -1, dy: -1).contains(place), "\(part): \(place)")
        }
        let zoom = parts[2]
        #expect(zoom.accessibilityPerformIncrement() && abs(model.edit.zooms[0].start - 1.1) < 0.001)
        #expect(zoom.accessibilityPerformDecrement() && abs(model.edit.zooms[0].start - 1) < 0.001)
        // At the end of its way it says so.
        let start = parts[1]
        #expect(!start.accessibilityPerformDecrement())
        start.setAccessibilityValue(2.0)
        #expect(abs(model.kept.lowerBound - 2) < 0.001)
        // The same element while the part is there, or VoiceOver would lose its place.
        #expect((view.accessibilityChildren() as? [PartElement])?[2] === zoom)
        #expect(zoom.accessibilityPerformPress() && model.selected == model.edit.zooms[0].id)
        zoom.setAccessibilityFocused(true)
        #expect(view.accessibilityFocusedUIElement as? PartElement === zoom && zoom.isAccessibilityFocused())
        #expect(zoom.accessibilityCustomActions()?.first?.handler?() == true && model.edit.zooms.count == 1 && view.accessibilityChildren()?.count == 6)
    }

    @Test func timesAreSaidInWords() {
        // The point or the comma is the region's.
        func said(_ time: Double) -> String { T.spoken(time).replacingOccurrences(of: ",", with: ".") }
        #expect([2.44, 65, 120.04, 59.97].map(said) == ["2.4 seconds", "1 minute 5.0 seconds", "2 minutes 0.0 seconds", "1 minute 0.0 seconds"])
    }

    /// Goes through the window as VoiceOver does: whatever can be pressed, moved or chosen says what it is.
    @Test func nothingInTheEditorIsNameless() async throws {
        _ = NSApplication.shared
        let model = try await model()
        defer { remove(model) }
        for selected in [nil, model.edit.zooms[0].id] {
            model.selected = selected
            let found = try await controls(model), names = found.map(\.name), all = Comment(rawValue: "\(found)")
            #expect(!found.isEmpty && !names.contains(""), all)
            // A name twice in one line is read twice.
            #expect(!names.contains { name in name.components(separatedBy: ", ").count == 2 && Set(name.components(separatedBy: ", ")).count == 1 }, all)
            for choice in BackdropChoice.all { #expect(found.contains { $0.role == "AXButton" && $0.name == choice.id }, "\(choice.id)") }
            #expect(found.filter(\.isSelected).map(\.name) == [T.violet], all)
            for name in [T.play, T.addZoom, T.format, T.fitting, T.ownColor, T.backdropPicture, T.margin, T.pointerSize, T.smoothing, T.export, T.playhead, T.zoomEnd(2)] { #expect(names.contains(name), "\(name): \(all)") }
            #expect(names.contains(T.closeness) == (selected != nil) && names.contains(T.deleteZoom) == (selected != nil), all)
            // A slider tells how much as it is written beside it, not as a part of one.
            #expect(found.first { $0.name == T.margin }?.value == "7%" || found.first { $0.name == T.margin }?.value == "%7", all)
        }
    }

    private struct Control { let role: String, name: String, value: String, isSelected: Bool }

    private func controls(_ model: FilmModel) async throws -> [Control] {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 1400), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: EditorView(model: model, preview: AnyView(Color.black)))
        window.contentView = view
        // SwiftUI makes its part of the tree only once somebody listens; VoiceOver says so to the app like this.
        let listens = "accessibilityEnhancedUserInterface"
        NSApp.setValue(true, forKey: listens)
        defer { NSApp.setValue(false, forKey: listens) }
        for _ in 0..<8 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        let roles: Set<String> = ["AXButton", "AXSlider", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXRadioGroup", "AXRadioButton", "AXColorWell"]
        var found: [Control] = []
        // Asked by selector: SwiftUI's nodes answer without declaring that they do.
        func walk(_ any: Any, _ depth: Int) {
            guard depth < 40, let one = any as? NSObject else { return }
            func ask(_ name: String) -> Any? { one.responds(to: Selector((name))) ? one.perform(Selector((name)))?.takeUnretainedValue() : nil }
            if let role = ask("accessibilityRole") as? String, roles.contains(role) {
                let name = [ask("accessibilityLabel"), ask("accessibilityTitle")].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
                let isSelected = one.responds(to: #selector(NSAccessibilityProtocol.isAccessibilitySelected)) && one.value(forKey: "accessibilitySelected") as? Bool == true
                found.append(Control(role: role, name: name, value: ask("accessibilityValueDescription") as? String ?? "", isSelected: isSelected && role == "AXButton"))
            }
            (ask("accessibilityChildren") as? [Any])?.forEach { walk($0, depth + 1) }
        }
        walk(view, 0)
        return found
    }

    @Test func everyBackgroundHasItsOwnName() {
        let names = BackdropChoice.all.map(\.id)
        #expect(names.count == 10 && Set(names).count == 10 && !names.contains(""))
        #expect(BackdropChoice.all.first?.backdrop == FilmEdit().backdrop)
    }

    // MARK: Colors

    @Test func writingIsReadableOnItsGround() {
        let quiet = Contrast.over(TimelineView.quiet, TimelineView.ground)
        #expect(Contrast.ratio(quiet, TimelineView.ground) >= Contrast.text)
        #expect(abs(Contrast.ratio(.black, .white) - 21) < 0.01 && abs(Contrast.ratio(.red, .red) - 1) < 0.01)
        // Whatever color the person has chosen for their Mac.
        for accent in [NSColor.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray, .systemBrown, .systemTeal] {
            for isSelected in [true, false] {
                let fill = TimelineView.fill(isSelected: isSelected, accent: accent)
                #expect(Contrast.ratio(Contrast.ink(on: fill), fill) >= Contrast.text, "\(accent) \(isSelected)")
            }
        }
        // The mark of the chosen background.
        for choice in BackdropChoice.all { #expect(Contrast.ratio(Contrast.ink(on: choice.middle, needs: Contrast.mark), choice.middle) >= Contrast.mark, "\(choice.id)") }
    }
}
