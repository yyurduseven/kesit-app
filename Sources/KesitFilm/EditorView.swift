import AppKit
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
            .background(Color(white: 0.11))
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
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 15)).frame(width: 30, height: 24)
            }
            .help(model.isPlaying ? T.pause : T.play)
            .accessibilityLabel(model.isPlaying ? T.pause : T.play)
            Text(TimelineView.clock(max(0, model.time - model.kept.lowerBound), tenths: true) + " / " + TimelineView.clock(model.length, tenths: true))
                .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Button { model.addZoom(at: model.time) } label: { Label(T.addZoom, systemImage: "plus.magnifyingglass") }
        }
        .controlSize(.regular)
    }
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
            Text(title).font(.system(size: 13, weight: .semibold))
            content
        }
    }
}

private struct Help: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct Amount: View {
    let title: String
    let range: ClosedRange<Double>
    let shown: (Double) -> String
    let value: Binding<Double>

    init(_ title: String, _ range: ClosedRange<Double>, _ value: Binding<Double>, shown: @escaping (Double) -> String) { (self.title, self.range, self.value, self.shown) = (title, range, value, shown) }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: 74, alignment: .leading)
            Slider(value: value, in: range).controlSize(.small).accessibilityLabel(title)
            Text(shown(value.wrappedValue)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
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
                VStack(alignment: .leading) { Text(model.preset.map { "\($0.group): \($0.name)" } ?? "\(model.edit.format.width) × \(model.edit.format.height)") }
            }
            if let preset = model.preset { Help(preset.detail) }
            Picker("", selection: model.binding(\.fills, "doldur")) {
                Text(T.whole).tag(false)
                Text(T.fills).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            if model.edit.fills { Help(T.fillsHelp) }
            if let warning = model.previewWarning { Label(warning, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var groups: [String] { FilmPreset.all.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }
}

private struct BackdropPart: View {
    let model: FilmModel
    @State private var isChoosing = false

    static let choices: [Backdrop] = [
        FilmEdit().backdrop, .gradient(.init(0.10, 0.35, 0.90), .init(0.35, 0.80, 0.90)), .gradient(.init(0.04, 0.42, 0.40), .init(0.56, 0.84, 0.52)),
        .gradient(.init(0.98, 0.58, 0.25), .init(0.90, 0.25, 0.50)), .gradient(.init(0.06, 0.09, 0.22), .init(0.28, 0.20, 0.48)), .gradient(.init(0.95, 0.90, 0.82), .init(0.88, 0.72, 0.62)),
        .gradient(.init(0.94, 0.95, 0.97), .init(0.78, 0.82, 0.88)), .color(.init(0.97, 0.97, 0.97)), .color(.init(0.07, 0.07, 0.08)), .color(.init(0.13, 0.36, 0.86)),
    ]

    var body: some View {
        Part(title: T.backdrop) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(Array(Self.choices.enumerated()), id: \.offset) { _, choice in
                    Button { model.change("arka") { $0.backdrop = choice } } label: {
                        RoundedRectangle(cornerRadius: 7).fill(Self.style(choice)).frame(height: 34)
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(model.edit.backdrop == choice ? 1 : 0.15), lineWidth: model.edit.backdrop == choice ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                ColorPicker(T.ownColor, selection: Binding(get: { Self.color(ownColor) }, set: { color in
                    guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
                    model.change("renk") { $0.backdrop = .color(.init(color.redComponent, color.greenComponent, color.blueComponent)) }
                }), supportsOpacity: false).font(.system(size: 12)).fixedSize()
                Spacer()
                Button(T.picture) { isChoosing = true }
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
            Toggle(T.showsPointer, isOn: Binding(get: { !model.edit.hidesPointer }, set: { shows in model.change("imlec") { $0.hidesPointer = !shows } })).font(.system(size: 12))
            Group {
                Toggle(T.hidesStillPointer, isOn: model.binding(\.hidesStillPointer, "duran")).font(.system(size: 12)).help(T.hidesStillPointerHelp)
                Amount(T.size, 0.5...4, model.binding(\.pointerSize, "imlecboyu"), shown: Amount.times)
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
            })).font(.system(size: 12))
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
            Help(T.zoomHelp)
            Help(T.trimHelp)
            if !model.track.clicks.isEmpty { Button(T.resetZooms) { model.resetZooms() }.controlSize(.small) }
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
                    ProgressView(value: part) { Text("\(T.exporting) \(Words.percent(part))").font(.system(size: 12).monospacedDigit()) }
                    Button(T.cancel) { model.stopExport() }
                }
            case let .done(file):
                Label(T.saved(file.lastPathComponent), systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.green).lineLimit(2).truncationMode(.middle)
                HStack {
                    Button(T.show) { NSWorkspace.shared.activateFileViewerSelecting([file]) }.controlSize(.large)
                    Button(T.play) { NSWorkspace.shared.open(file) }.controlSize(.large)
                }
            case let .failed(why):
                Label("\(T.exportFailed). \(why)", systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                button
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var button: some View {
        Button { model.export() } label: { Text(T.export).frame(maxWidth: .infinity) }
            .controlSize(.large).buttonStyle(.borderedProminent)
    }
}
