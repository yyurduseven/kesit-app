import AVFoundation
import CoreGraphics
import Foundation

/// A recording and its edit, together in one folder that Finder shows as a file: the video as it was recorded, the
/// pointer's way beside it, and what the editor changed. The recording itself is never changed.
public struct FilmProject: Sendable {
    public static let ext = "kesitfilm"

    public struct Info: Codable, Equatable, Sendable {
        /// Pixels per point of the recorded screen.
        public var scale: Double
        public init(scale: Double) { self.scale = scale }
    }

    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public var video: URL { folder.appendingPathComponent("kayit.mov") }
    private var trackFile: URL { folder.appendingPathComponent("imlec.json") }
    private var infoFile: URL { folder.appendingPathComponent("bilgi.json") }
    private var editFile: URL { folder.appendingPathComponent("duzen.json") }

    public func track() -> PointerTrack { read(trackFile) ?? PointerTrack() }
    public func info() -> Info { read(infoFile) ?? Info(scale: 2) }
    /// Nil until the editor has been open once.
    public func edit() -> FilmEdit? { read(editFile) }

    public func save(_ track: PointerTrack) throws { try write(track, trackFile) }
    public func save(_ info: Info) throws { try write(info, infoFile) }
    public func save(_ edit: FilmEdit) throws { try write(edit, editFile) }

    /// A recording that never began leaves a folder that can't be opened. It goes, if nothing is in it but what the recorder
    /// itself puts beside a video.
    public func discardIfEmpty() {
        let manager = FileManager.default
        guard folder.pathExtension == Self.ext, let names = try? manager.contentsOfDirectory(atPath: folder.path),
              Set(names).isSubset(of: [trackFile.lastPathComponent, infoFile.lastPathComponent]) else { return }
        try? manager.removeItem(at: folder)
    }

    /// Whether there is a video that opens, even one that was cut short.
    public func opens() async -> Bool { ((try? await AVURLAsset(url: video).load(.duration).seconds) ?? 0) > 0.1 }

    /// The edit a new film begins with: the zooms are there already.
    public func firstEdit(duration: Double, like last: FilmEdit? = nil) -> FilmEdit {
        // The look stays as the person left it in the last film; the zooms and the cut belong to one film only.
        var edit = last ?? FilmEdit()
        if case .picture = edit.backdrop { edit.backdrop = FilmEdit().backdrop }
        (edit.trimStart, edit.trimEnd) = (0, nil)
        edit.zooms = AutoZoom.zooms(for: track().clicks, duration: duration)
        return edit
    }

    /// Copies a picture into the project for its backdrop, so the film doesn't lose it when the original moves.
    public func adopt(_ picture: URL) throws -> Backdrop {
        let name = "arka-\(UUID().uuidString.prefix(8)).\(picture.pathExtension.lowercased())"
        try FileManager.default.copyItem(at: picture, to: folder.appendingPathComponent(name))
        return .picture(name)
    }

    private func read<Value: Decodable>(_ file: URL) -> Value? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } }
    private func write(_ value: some Encodable, _ file: URL) throws { try JSONEncoder().encode(value).write(to: file, options: .atomic) }
}

/// Ready sizes, by where the film goes.
public struct FilmPreset: Equatable, Identifiable, Sendable {
    public let id: String
    public let group: String
    public let name: String
    public let format: FilmFormat
    /// Apple's limits for app previews: 15 to 30 seconds, and a sound track even if it is silent.
    public var isPreview = false

    public var detail: String { "\(format.width) × \(format.height), \(T.rate(format.rate))" }

    public static let all: [FilmPreset] = [
        .init(id: "genis", group: T.wide, name: T.wideName, format: .init(width: 1920, height: 1080)),
        .init(id: "genis4k", group: T.wide, name: T.wideName + " 4K", format: .init(width: 3840, height: 2160, codec: .hevc)),
        .init(id: "dik", group: T.tall, name: "Reels, TikTok, Shorts", format: .init(width: 1080, height: 1920)),
        .init(id: "dik4k", group: T.tall, name: T.tall4K, format: .init(width: 2160, height: 3840, codec: .hevc)),
        .init(id: "kare", group: T.square, name: "Instagram, X", format: .init(width: 1080, height: 1080)),
        .init(id: "kare4k", group: T.square, name: T.square4K, format: .init(width: 2160, height: 2160, codec: .hevc)),
        .init(id: "mac", group: "App Store", name: "Mac", format: .init(width: 1920, height: 1080, rate: 30), isPreview: true),
        .init(id: "iphone", group: "App Store", name: "iPhone", format: .init(width: 886, height: 1920, rate: 30), isPreview: true),
        .init(id: "ipad", group: "App Store", name: "iPad", format: .init(width: 1200, height: 1600, rate: 30), isPreview: true),
    ]

    public static let previewLength = 15.0...30.0
}
