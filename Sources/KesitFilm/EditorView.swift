import AppKit
import KesitLook
import KesitWords
import SwiftUI
import UniformTypeIdentifiers

/// The editor: the film on the left, its look on the right, its time below.
struct EditorView: View {
    let model: FilmModel
    let preview: AnyView

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                Transport(model: model).padding(.horizontal, 18).padding(.top, 10)
                Timeline(model: model).frame(height: TimelineView.height).padding(.top, 2)
            }
            .background(Color(nsColor: TimelineView.ground))
            Rectangle().fill(Color(white: 0.24)).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView { Sidebar(model: model).padding(18) }
                Divider()
                SaveBar(model: model).padding(16)
            }
            .frame(width: 292)
            .background(Color(white: 0.145))
        }
        .preferredColorScheme(.dark)
    }
}

private struct Timeline: NSViewRepresentable {
    let model: FilmModel
    func makeNSView(context: Context) -> TimelineView { TimelineView(model: model) }
    func updateNSView(_ view: TimelineView, context: Context) {}
}

private struct Transport: View {
    let model: FilmModel

    var body: some View {
        HStack(spacing: 12) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 30, height: 24)
            }
            .help(model.isPlaying ? T.pause : T.play)
            .accessibilityLabel(model.isPlaying ? T.pause : T.play)
            Text(TimelineView.clock(now, tenths: true) + " / " + TimelineView.clock(model.length, tenths: true))
                .font(.callout.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityLabel(T.position(T.spoken(now), T.spoken(model.length)))
            Spacer()
            Button { model.addZoom(at: model.time) } label: { Label(T.addZoom, systemImage: "plus.magnifyingglass") }
        }
        .controlSize(.regular)
    }

    private var now: Double { max(0, model.time - model.kept.lowerBound) }
}

private struct Sidebar: View {
    let model: FilmModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let zoom = model.selectedZoom { ZoomPart(model: model, zoom: zoom) }
            FormatPart(model: model)
            BackdropPart(model: model)
            PointerPart(model: model)
            if model.selectedZoom == nil { ZoomsPart(model: model) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Part<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content
        }
        // Together, so that VoiceOver says whose size or whose place it is reading.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct Help: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct Amount: View {
    let title: String
    let range: ClosedRange<Double>
    let shown: (Double) -> String
    let value: Binding<Double>
    /// Its name where the title alone says too little.
    let name: String
    // The words and the number beside the slider grow with their text.
    @ScaledMetric(relativeTo: .callout) private var titleWidth = 74
    @ScaledMetric(relativeTo: .subheadline) private var numberWidth = 38

    init(_ title: String, name: String? = nil, _ range: ClosedRange<Double>, _ value: Binding<Double>, shown: @escaping (Double) -> String) {
        (self.title, self.name, self.range, self.value, self.shown) = (title, name ?? title, range, value, shown)
    }

    var body: some View {
        // The slider says both what it is and how much, so VoiceOver passes over the two texts.
        HStack(spacing: 8) {
            Text(title).font(.callout).frame(width: titleWidth, alignment: .leading).accessibilityHidden(true)
            Slider(value: value, in: range).controlSize(.small).accessibilityLabel(name).accessibilityValue(shown(value.wrappedValue))
            Text(shown(value.wrappedValue)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: numberWidth, alignment: .trailing).accessibilityHidden(true)
        }
    }

    static func percent(_ value: Double) -> String { Words.percent(value) }
    static func times(_ value: Double) -> String { Words.decimal(value) + "×" }
}

extension FilmModel {
    /// A slider's or a switch's value, changed through the one place that remembers steps back.
    func binding<Value>(_ path: WritableKeyPath<FilmEdit, Value>, _ what: String) -> Binding<Value> {
        Binding(get: { self.edit[keyPath: path] }, set: { value in self.change(what) { $0[keyPath: path] = value } })
    }
}

private struct FormatPart: View {
    let model: FilmModel

    var body: some View {
        Part(title: T.format) {
            Menu {
                ForEach(groups, id: \.self) { group in
                    Section(group) {
                        ForEach(FilmPreset.all.filter { $0.group == group }) { preset in
                            Button { model.choose(preset) } label: { Text("\(preset.name)  (\(preset.detail))") }
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading) { Text(format) }
            }
            .accessibilityLabel(T.format).accessibilityValue(format)
            if let preset = model.preset { Help(preset.detail) }
            Picker(T.fitting, selection: model.binding(\.fills, "doldur")) {
                Text(T.whole).tag(false)
                Text(T.fills).tag(true)
            }
            // Its title is hidden from the eye only; a label besides would be read as well.
            .pickerStyle(.segmented).labelsHidden()
            if model.edit.fills { Help(T.fillsHelp) }
            if let warning = model.previewWarning { Label(warning, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var format: String { model.preset.map { "\($0.group): \($0.name)" } ?? "\(model.edit.format.width) × \(model.edit.format.height)" }

    private var groups: [String] { FilmPreset.all.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }
}

/// A background to choose, and what it is called where it can't be seen.
struct BackdropChoice: Identifiable {
    let id: String
    let backdrop: Backdrop

    static let all: [BackdropChoice] = [
        .init(id: T.violet, backdrop: FilmEdit().backdrop),
        .init(id: T.blue, backdrop: .gradient(.init(0.10, 0.35, 0.90), .init(0.35, 0.80, 0.90))),
        .init(id: T.green, backdrop: .gradient(.init(0.04, 0.42, 0.40), .init(0.56, 0.84, 0.52))),
        .init(id: T.orange, backdrop: .gradient(.init(0.98, 0.58, 0.25), .init(0.90, 0.25, 0.50))),
        .init(id: T.night, backdrop: .gradient(.init(0.06, 0.09, 0.22), .init(0.28, 0.20, 0.48))),
        .init(id: T.sand, backdrop: .gradient(.init(0.95, 0.90, 0.82), .init(0.88, 0.72, 0.62))),
        .init(id: T.silver, backdrop: .gradient(.init(0.94, 0.95, 0.97), .init(0.78, 0.82, 0.88))),
        .init(id: T.white, backdrop: .color(.init(0.97, 0.97, 0.97))),
        .init(id: T.black, backdrop: .color(.init(0.07, 0.07, 0.08))),
        .init(id: T.solidBlue, backdrop: .color(.init(0.13, 0.36, 0.86))),
    ]

    /// Its color in the middle, where the mark of the chosen one stands.
    var middle: NSColor {
        func color(_ red: Double, _ green: Double, _ blue: Double) -> NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
        return switch backdrop {
        case let .color(one): color(one.red, one.green, one.blue)
        case let .gradient(first, second): color((first.red + second.red) / 2, (first.green + second.green) / 2, (first.blue + second.blue) / 2)
        case .picture: .gray
        }
    }
}

private struct BackdropPart: View {
    let model: FilmModel
    @State private var isChoosing = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Part(title: T.backdrop) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(BackdropChoice.all) { choice in
                    let isChosen = model.edit.backdrop == choice.backdrop
                    Button { model.change("arka") { $0.backdrop = choice.backdrop } } label: {
                        RoundedRectangle(cornerRadius: 7).fill(Self.style(choice.backdrop)).frame(height: 34)
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(isChosen ? 1 : contrast == .increased ? 0.6 : 0.15), lineWidth: isChosen ? 2 : 1))
                            // The white edge alone can't be seen on the light ones.
                            .overlay { if isChosen { Image(systemName: "checkmark").font(.headline).foregroundStyle(Color(nsColor: Contrast.ink(on: choice.middle, needs: Contrast.mark))) } }
                    }
                    .buttonStyle(.plain)
                    .help(choice.id)
                    .accessibilityLabel(choice.id)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            HStack {
                ColorPicker(T.ownColor, selection: Binding(get: { Self.color(ownColor) }, set: { color in
                    guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
                    model.change("renk") { $0.backdrop = .color(.init(color.redComponent, color.greenComponent, color.blueComponent)) }
                }), supportsOpacity: false).font(.callout).fixedSize().accessibilityLabel(T.ownColor)
                Spacer()
                Button(T.picture) { isChoosing = true }.accessibilityLabel(T.backdropPicture)
            }
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image]) { if case let .success(file) = $0 { model.setBackdrop(picture: file) } }
            Group {
                Amount(T.margin, 0...0.2, model.binding(\.margin, "pay"), shown: Amount.percent)
                Amount(T.corner, 0...0.06, model.binding(\.corner, "kose")) { Words.percent($0, tenths: true) }
                Amount(T.shadow, 0...1, model.binding(\.shadow, "golge"), shown: Amount.percent)
            }
            .disabled(model.edit.fills)
            .opacity(model.edit.fills ? 0.4 : 1)
        }
    }

    private var ownColor: FilmColor { if case let .color(color) = model.edit.backdrop { color } else { FilmColor(0.13, 0.36, 0.86) } }
    static func color(_ color: FilmColor) -> Color { Color(.sRGB, red: color.red, green: color.green, blue: color.blue) }

    static func style(_ backdrop: Backdrop) -> AnyShapeStyle {
        switch backdrop {
        case let .color(one): AnyShapeStyle(color(one))
        case let .gradient(first, second): AnyShapeStyle(LinearGradient(colors: [color(first), color(second)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .picture: AnyShapeStyle(.gray)
        }
    }
}

private struct PointerPart: View {
    let model: FilmModel

    var body: some View {
        Part(title: T.pointer) {
            Toggle(T.showsPointer, isOn: Binding(get: { !model.edit.hidesPointer }, set: { shows in model.change("imlec") { $0.hidesPointer = !shows } })).font(.callout)
            Group {
                Toggle(T.hidesStillPointer, isOn: model.binding(\.hidesStillPointer, "duran")).font(.callout).help(T.hidesStillPointerHelp)
                Amount(T.size, name: T.pointerSize, 0.5...4, model.binding(\.pointerSize, "imlecboyu"), shown: Amount.times)
                Amount(T.smoothing, 0...1, model.binding(\.smoothing, "yumusak"), shown: Amount.percent)
            }
            .disabled(model.edit.hidesPointer)
        }
    }
}

private struct ZoomPart: View {
    let model: FilmModel
    let zoom: Zoom

    var body: some View {
        Part(title: T.zoom) {
            Amount(T.closeness, Zoom.scales, Binding(get: { zoom.scale }, set: { value in update("yakin") { $0.scale = value } }), shown: Amount.times)
            Toggle(T.follows, isOn: Binding(get: { zoom.followsPointer }, set: { follows in
                update("izle") { zoom in
                    let place = model.track.position(at: (zoom.start + zoom.end) / 2) ?? CGPoint(x: 0.5, y: 0.5)
                    (zoom.x, zoom.y) = follows ? (nil, nil) : (max(0, min(1, place.x)), max(0, min(1, place.y)))
                }
            })).font(.callout)
            Help(T.placeHelp)
            Button(role: .destructive) { model.deleteSelected() } label: { Label(T.deleteZoom, systemImage: "trash") }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.16)))
    }

    private func update(_ what: String, _ change: (inout Zoom) -> Void) {
        model.change("\(what) \(zoom.id)") { edit in if let index = edit.zooms.firstIndex(where: { $0.id == zoom.id }) { change(&edit.zooms[index]) } }
    }
}

private struct ZoomsPart: View {
    let model: FilmModel

    var body: some View {
        Part(title: T.zooms) {
            // Before the help: in a window as it opens, the last line here is under the edge.
            if !model.track.clicks.isEmpty { Button(T.resetZooms) { model.resetZooms() }.controlSize(.small) }
            Help(T.zoomHelp)
            Help(T.trimHelp)
            Help(T.keysHelp)
        }
    }
}

private struct SaveBar: View {
    let model: FilmModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.saving {
            case .none: button
            case let .running(part):
                HStack {
                    ProgressView(value: part) { Text("\(T.exporting) \(Words.percent(part))").font(.callout.monospacedDigit()) }
                    Button(T.cancel) { model.stopExport() }
                }
            case let .done(file):
                Label(T.saved(file.lastPathComponent), systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green).lineLimit(2).truncationMode(.middle)
                HStack {
                    Button(T.show) { NSWorkspace.shared.activateFileViewerSelecting([file]) }.controlSize(.large)
                    Button(T.play) { NSWorkspace.shared.open(file) }.controlSize(.large)
                }
            case let .failed(why):
                Label("\(T.exportFailed). \(why)", systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                button
            }
        }
        .frame(maxWidth: .infinity)
        // Nobody who listens would come by here to hear that it is over.
        .onChange(of: outcome) { _, outcome in if let outcome { AccessibilityNotification.Announcement(outcome).post() } }
    }

    private var outcome: String? {
        switch model.saving {
        case let .done(file): T.saved(file.lastPathComponent)
        case let .failed(why): "\(T.exportFailed). \(why)"
        case .none, .running: nil
        }
    }

    private var button: some View {
        Button { model.export() } label: { Text(T.export).frame(maxWidth: .infinity) }
            .controlSize(.large).buttonStyle(.borderedProminent)
    }
}
