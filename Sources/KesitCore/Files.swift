import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// PNG files and small pictures of them.
public enum PNG {
    /// Writes the image as a PNG that remembers its density, so a Retina capture pastes at the size it had on screen.
    /// It goes straight to the file: gathered in memory first, the encoder's buffers leave twice as much behind (15 MB
    /// against 7 after 20 captures).
    public static func write(_ image: CGImage, scale: CGFloat, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        return finish(destination, image, scale)
    }

    /// The same PNG in memory, for a clipboard that has to be filled when no file can be written: a full disk.
    public static func data(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil), finish(destination, image, scale) else { return nil }
        return data as Data
    }

    private static func finish(_ destination: CGImageDestination, _ image: CGImage, _ scale: CGFloat) -> Bool {
        let density = 72 * scale
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// The whole image and its density, for drawing on it later.
    public static func read(_ url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let density = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        return (image, CGFloat(max(1, (density / 72 * 4).rounded() / 4)))
    }

    /// A picture no larger than `side` pixels; the file is decoded without keeping it in memory.
    public static func thumbnail(_ url: URL, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// A smaller copy of an image in memory.
    public static func thumbnail(_ image: CGImage, side: Int) -> CGImage? {
        let factor = min(1, CGFloat(side) / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * factor)), height = max(1, Int(CGFloat(image.height) * factor))
        guard let context = Bitmap.context(width: width, height: height, like: image) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

public enum FileMove {
    /// Puts a finished file in its place, over an older version if there is one. Never leaves half a file there, and when it
    /// fails the finished file is still where it was.
    public static func put(_ file: URL, at place: URL) throws {
        let manager = FileManager.default, isTaken = manager.fileExists(atPath: place.path), isNear = areOnOneDisk(file, place.deletingLastPathComponent())
        if !isTaken, isNear { return try manager.moveItem(at: file, to: place) }
        // One file takes another's place only on the same disk ("Cross-device link" otherwise), and the person's folder may
        // be on another one; moved there directly, a disk that fills up on the way would keep half of it. macOS names a folder
        // on the right disk for the step between.
        let between = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: place, create: true)
        defer { try? manager.removeItem(at: between) }
        let near = between.appendingPathComponent(place.lastPathComponent)
        if isNear { try manager.moveItem(at: file, to: near) } else { try manager.copyItem(at: file, to: near) }
        do {
            if isTaken { _ = try manager.replaceItemAt(place, withItemAt: near) } else { try manager.moveItem(at: near, to: place) }
        } catch {
            if isNear { try? manager.moveItem(at: near, to: file) }
            throw error
        }
        if !isNear { try? manager.removeItem(at: file) }
    }

    private static func areOnOneDisk(_ one: URL, _ other: URL) -> Bool {
        func disk(_ url: URL) -> NSObject? { try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject }
        guard let first = disk(one), let second = disk(other) else { return true }
        return first.isEqual(second)
    }
}

/// What became of a capture: what the preview may say about it.
public enum CaptureResult: Equatable, Sendable {
    case savedAndCopied, saved, copied
    /// Neither worked, or saving was all that was asked and it failed: the picture waits among the last captures.
    case kept

    public init(isSaved: Bool, isCopied: Bool) {
        self = isSaved ? (isCopied ? .savedAndCopied : .saved) : isCopied ? .copied : .kept
    }
}

public enum FileNaming {
    /// "Kesit 2026-12-22 14.05.09": sorts by time in Finder and has no colons, which Finder shows as slashes.
    /// Always the Gregorian year, whatever calendar the Mac shows.
    public static func name(for date: Date, prefix: String = "Kesit", calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { let v = value ?? 0; return v < 10 ? "0\(v)" : "\(v)" }
        let time = "\(c.year ?? 0)-\(two(c.month))-\(two(c.day)) \(two(c.hour)).\(two(c.minute)).\(two(c.second))", start = usable(prefix)
        return start.isEmpty ? time : "\(start) \(time)"
    }

    /// What someone typed, as the start of a file name: without the two characters that divide folders, without a dot in
    /// front, which would hide the file, and not longer than leaves room for the date.
    public static func usable(_ prefix: String) -> String {
        var name = prefix.map { "/:\n\r\t\0".contains($0) ? "-" : String($0) }.joined().trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        return String(name.prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    /// A file that doesn't exist yet: the name, then the name with (2), (3)…
    public static func freeURL(in folder: URL, name: String, ext: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = folder.appendingPathComponent("\(name).\(ext)")
        var number = 2
        while exists(url) {
            url = folder.appendingPathComponent("\(name) (\(number)).\(ext)")
            number += 1
        }
        return url
    }
}

/// One capture the menu can offer again.
public struct Capture: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case image, video }

    public var id: UUID
    public var kind: Kind
    /// The app's own copy, for a capture that was only copied, or drawn on after it was saved.
    public var cached: URL?
    /// The file in the person's folder.
    public var saved: URL?

    public init(id: UUID = UUID(), kind: Kind, cached: URL? = nil, saved: URL? = nil) {
        self.id = id
        self.kind = kind
        self.cached = cached
        self.saved = saved
    }

    /// The newest version of the capture.
    public var file: URL? { cached ?? saved }
}

/// The last few captures. Copied ones have no file of their own, so the app keeps a copy in its cache folder and
/// deletes it when the capture falls off the list. Files in the person's folder are never deleted.
///
/// A capture that was to be saved and couldn't be is another matter: the copy here is the only one. It lies in a folder of
/// its own, outside the caches that macOS may empty, doesn't count towards the limit and is never deleted, until it is in
/// the person's folder.
public final class RecentCaptures: Sendable {
    public let folder: URL
    /// Every picture in it still has to be saved, under the name it has there. The folder is all there is to know: no list
    /// that could break stands between the person and their capture.
    public let waiting: URL?
    public let limit: Int
    private var index: URL { folder.appendingPathComponent("liste.json") }
    private var aside: URL { folder.appendingPathComponent("liste-bozuk.json") }

    public init(folder: URL, waiting: URL? = nil, limit: Int = 5) {
        self.folder = folder
        self.waiting = waiting
        self.limit = limit
    }

    // MARK: Waiting to be saved

    /// Whether the only copy of this capture waits to be saved.
    public func waits(_ capture: Capture) -> Bool { capture.cached.map(isWaiting) ?? false }

    /// By its name: one path can be written in two ways, and once the file has moved macOS can't tell that they are one.
    private func waits(_ capture: Capture, as file: URL) -> Bool { waits(capture) && capture.cached?.lastPathComponent == file.lastPathComponent }

    private func isWaiting(_ file: URL) -> Bool {
        guard let waiting else { return false }
        return file.deletingLastPathComponent().standardizedFileURL.path == waiting.standardizedFileURL.path
    }

    /// Oldest first: their names begin alike and go on with the date.
    public func waitingFiles() -> [URL] {
        guard let waiting, let files = try? FileManager.default.contentsOfDirectory(at: waiting, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Tries once more to save what waits, and says what went where. A capture whose saved file was drawn on takes that
    /// file's place, as it would have the first time. What still can't be saved goes on waiting.
    public func saveWaiting(into folder: URL) -> [(from: URL, to: URL)] {
        let files = waitingFiles()
        guard !files.isEmpty else { return [] }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let captures = list()
        return files.compactMap { file in
            let earlier = captures.first { waits($0, as: file) }?.saved
            let place = earlier ?? FileNaming.freeURL(in: folder, name: file.deletingPathExtension().lastPathComponent, ext: file.pathExtension)
            return (try? FileMove.put(file, at: place)).map { (file, place) }
        }
    }

    /// The list learns where they are now.
    public func noteSaved(_ moves: [(from: URL, to: URL)]) {
        guard !moves.isEmpty, let data = try? Data(contentsOf: index), var all = try? JSONDecoder().decode([Capture].self, from: data) else { return }
        for (from, to) in moves {
            guard let place = all.firstIndex(where: { waits($0, as: from) }) else { continue }
            (all[place].cached, all[place].saved) = (nil, to)
        }
        try? JSONEncoder().encode(all).write(to: index, options: .atomic)
    }

    // MARK: The list

    /// A small picture of the capture, made with it: the menu and the preview show this and never open the whole file,
    /// which would leave megabytes behind in the app each time.
    public func smallPicture(of capture: Capture) -> URL { folder.appendingPathComponent("kucuk-\(capture.id.uuidString).png") }

    /// Newest first, without those whose file is gone.
    public func list() -> [Capture] {
        guard FileManager.default.fileExists(atPath: index.path) else { return [] }
        guard let data = try? Data(contentsOf: index), let all = try? JSONDecoder().decode([Capture].self, from: data) else { return rebuilt() }
        return all.filter { $0.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    }

    /// The list can't be read, and taken for empty it once cost everything it knew: the next `sweep` deleted the copies, among
    /// them captures that could not be saved anywhere else. It is put aside and made anew from the pictures that are here.
    private func rebuilt() -> [Capture] {
        let manager = FileManager.default
        // What the app itself writes on the way to a capture: a new picture, a drawing, the small pictures.
        let own = ["kucuk-", "yeni-", "cizim-"], files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func age(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        let pictures = files.filter { file in file.pathExtension == "png" && !own.contains { file.lastPathComponent.hasPrefix($0) } }.sorted { age($0) > age($1) }
        let captures = pictures.map { Capture(kind: .image, cached: $0) }
        try? manager.removeItem(at: aside)
        guard (try? manager.moveItem(at: index, to: aside)) != nil else { return captures }
        try? JSONEncoder().encode(captures).write(to: index, options: .atomic)
        return captures
    }

    /// Puts a capture first, or replaces its older version in place.
    public func keep(_ capture: Capture) {
        var all = list()
        if let place = all.firstIndex(where: { $0.id == capture.id }) {
            if let old = all[place].cached, old != capture.cached {
                // A version that waits is given up only for a newer one that is saved or waits in its place. One that was only
                // copied leaves it: the person asked for the first to be saved.
                if !isWaiting(old) { removeCached(old) } else if capture.cached == nil || waits(capture) { try? FileManager.default.removeItem(at: old) }
            }
            all[place] = capture
        } else {
            all.insert(capture, at: 0)
        }
        let dropped = all.filter { !waits($0) }.dropFirst(limit)
        for capture in dropped {
            if let cached = capture.cached { removeCached(cached) }
            removeCached(smallPicture(of: capture))
        }
        all.removeAll { capture in dropped.contains { $0.id == capture.id } }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: index, options: .atomic)
    }

    /// Removes what a crash or a sudden shutdown left half done in the app's own folder: files nothing in the list knows.
    public func sweep() {
        let captures = list()
        // Without a list nothing can be told from a leftover: it was never written, or could not be read or written just now.
        guard (try? Data(contentsOf: index)).map({ (try? JSONDecoder().decode([Capture].self, from: $0)) != nil }) == true else { return }
        let known = Set(captures.compactMap { $0.cached?.lastPathComponent } + captures.map { smallPicture(of: $0).lastPathComponent } + [index.lastPathComponent, aside.lastPathComponent])
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !known.contains(file.lastPathComponent) {
            removeCached(file)
        }
    }

    /// Only files in the app's own cache folder are ever removed.
    private func removeCached(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
