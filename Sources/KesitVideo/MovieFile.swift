import Foundation

/// The header of an MP4 or QuickTime file (its `moov` box): which pictures and sounds there are, and when each is shown.
/// Changing it alone leaves every recorded byte as it is. AVFoundation's own writer was tried first: copying compressed
/// pictures it ignores a later end, moves some of their times and drops sound packets.
public struct MovieFile {
    public enum Trouble: Error, Equatable {
        /// `what` is not there or not as expected; the file is then better left alone.
        case unreadable(String)
    }

    /// One box: a kind of four letters, then either bytes or more boxes.
    final class Box {
        let kind: String
        var bytes: Data
        var boxes: [Box]

        init(_ kind: String, bytes: Data = Data(), boxes: [Box] = []) { (self.kind, self.bytes, self.boxes) = (kind, bytes, boxes) }

        static let holders: Set<String> = ["moov", "trak", "edts", "mdia", "minf", "stbl"]

        static func read(_ data: Data) throws -> [Box] {
            var boxes: [Box] = [], at = data.startIndex
            while at + 8 <= data.endIndex {
                let size = Int(data.number(at - data.startIndex, 4)), kind = String(decoding: data[(at + 4)..<(at + 8)], as: UTF8.self)
                // A QuickTime list of boxes may end with four zero bytes; sizes over 4 GB don't occur inside a header.
                guard size >= 8, at + size <= data.endIndex else { throw Trouble.unreadable(kind) }
                let inside = Data(data[(at + 8)..<(at + size)])
                boxes.append(holders.contains(kind) ? Box(kind, boxes: try read(inside)) : Box(kind, bytes: inside))
                at += size
            }
            return boxes
        }

        var data: Data {
            let inside = Self.holders.contains(kind) ? boxes.reduce(into: Data()) { $0.append($1.data) } : bytes
            var data = Data(count: 4)
            data.setNumber(UInt64(inside.count + 8), 0, 4)
            data.append(contentsOf: kind.utf8.prefix(4))
            data.append(inside)
            return data
        }

        func find(_ path: String...) throws -> Box {
            var box = self
            for kind in path {
                guard let next = box.boxes.first(where: { $0.kind == kind }) else { throw Trouble.unreadable(kind) }
                box = next
            }
            return box
        }
    }

    /// Where a box lies in the file.
    struct Place {
        let kind: String
        let start: UInt64
        let size: UInt64
        /// 8, or 16 for a box over 4 GB.
        let head: UInt64
    }

    public let url: URL
    let places: [Place]
    let header: Box

    public init(_ url: URL) throws {
        self.url = url
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        var places: [Place] = [], at: UInt64 = 0
        while at + 8 <= end {
            try file.seek(toOffset: at)
            guard let head = try file.read(upToCount: 16), head.count >= 8 else { break }
            let short = head.number(0, 4), isLong = short == 1 && head.count == 16
            let size = isLong ? head.number(8, 8) : short == 0 ? end - at : short
            guard size >= 8, at + size <= end else { throw Trouble.unreadable("dosya") }
            places.append(Place(kind: String(decoding: head[4..<8], as: UTF8.self), start: at, size: size, head: isLong ? 16 : 8))
            at += size
        }
        // A file in fragments keeps its times elsewhere.
        guard let moov = places.last(where: { $0.kind == "moov" }), !places.contains(where: { $0.kind == "moof" }), moov.size < 1 << 30 else { throw Trouble.unreadable("moov") }
        try file.seek(toOffset: moov.start + moov.head)
        guard let inside = try file.read(upToCount: Int(moov.size - moov.head)), inside.count == Int(moov.size - moov.head) else { throw Trouble.unreadable("moov") }
        self.places = places
        header = Box("moov", boxes: try Box.read(inside))
    }

    // MARK: Tracks

    enum Media: String { case pictures = "vide", sound = "soun" }

    func track(_ media: Media) -> Box? {
        header.boxes.first { box in
            guard box.kind == "trak", let kind = try? box.find("mdia", "hdlr") else { return false }
            return kind.bytes.count >= 12 && String(decoding: kind.bytes[8..<12], as: UTF8.self) == media.rawValue
        }
    }

    /// The clock of the whole movie, ticks a second.
    var timescale: UInt64 { get throws { try header.find("mvhd").field(.timescale) } }

    /// When the last picture or the last sound ends, in seconds; nil without any. A still screen's recording may say that
    /// the pictures are shown until the end while the last one is stored as over long before: the earlier of the two counts.
    public func end(ofPictures: Bool) throws -> Double? {
        guard let track = track(ofPictures ? .pictures : .sound) else { return nil }
        let shown = try Double(track.find("tkhd").field(.trackDuration)) / Double(timescale)
        guard ofPictures else { return shown }
        let media = try track.find("mdia", "mdhd")
        return try min(shown, Double(media.field(.duration)) / Double(max(1, media.field(.timescale))))
    }

    /// How long the whole movie says it is, in seconds.
    public var length: Double { get throws { try Double(header.find("mvhd").field(.duration)) / Double(timescale) } }

    /// How many pictures or sound packets a track has.
    func count(_ track: Box) throws -> UInt64 {
        let sizes = try track.find("mdia", "minf", "stbl", "stsz").bytes
        guard sizes.count >= 12 else { throw Trouble.unreadable("stsz") }
        return sizes.number(8, 4)
    }

    public var hasPictures: Bool { track(.pictures).flatMap { try? count($0) } ?? 0 > 0 }
    public var hasSound: Bool { track(.sound).flatMap { try? count($0) } ?? 0 > 0 }

    // MARK: Changes

    /// Keeps the last picture until `seconds`. Earlier than it ends now changes nothing.
    public func extendPictures(to seconds: Double) throws {
        guard let track = track(.pictures) else { throw Trouble.unreadable("vide") }
        let clock = try timescale, end = UInt64((seconds * Double(clock)).rounded()), head = try track.find("tkhd"), before = try head.field(.trackDuration)
        guard end < 1 << 32 else { return }
        // The part of the movie the track is shown in. Without a list it is all of the track, from the start.
        if end > before {
            if let edits = try? track.find("edts", "elst") {
                let wide = edits.bytes.first == 1, size = wide ? 20 : 12, count = Int(edits.bytes.number(4, 4)), last = 8 + (count - 1) * size
                guard count > 0, edits.bytes.count >= last + size else { throw Trouble.unreadable("elst") }
                edits.bytes.setNumber(edits.bytes.number(last, wide ? 8 : 4) + end - before, last, wide ? 8 : 4)
            }
            try head.setField(.trackDuration, end)
            let movie = try header.find("mvhd")
            try movie.setField(.duration, max(movie.field(.duration), end))
        }
        let media = try track.find("mdia", "mdhd"), length = try media.field(.duration), wanted = try UInt64((seconds * Double(media.field(.timescale))).rounded(.up))
        guard wanted > length else { return }
        // How long each picture stays, in the order they are stored: only the last one stays longer.
        let stays = try track.find("mdia", "minf", "stbl", "stts")
        guard stays.bytes.count >= 16, stays.bytes.number(4, 4) > 0 else { throw Trouble.unreadable("stts") }
        let runs = Int(stays.bytes.number(4, 4)), last = 8 + (runs - 1) * 8
        guard stays.bytes.count >= last + 8 else { throw Trouble.unreadable("stts") }
        let count = stays.bytes.number(last, 4), longer = stays.bytes.number(last + 4, 4) + wanted - length
        guard longer < 1 << 32 else { throw Trouble.unreadable("stts") }
        if count > 1 {
            stays.bytes.setNumber(count - 1, last, 4)
            var run = Data(count: 8)
            run.setNumber(1, 0, 4)
            run.setNumber(longer, 4, 4)
            stays.bytes.append(run)
            stays.bytes.setNumber(UInt64(runs + 1), 4, 4)
        } else { stays.bytes.setNumber(longer, last + 4, 4) }
        try media.setField(.duration, wanted)
    }

    /// Writes the file anew with the changed header. With `sound`, that file's sound takes the place of this one's; it has
    /// to run on the same movie clock. Every picture stays byte for byte.
    public func write(to target: URL, sound: MovieFile? = nil) throws {
        // On the same disk this copies nothing: macOS lets both files share their bytes.
        try FileManager.default.copyItem(at: url, to: target)
        let file = try FileHandle(forUpdating: target)
        defer { try? file.close() }
        guard let moov = places.last(where: { $0.kind == "moov" }) else { throw Trouble.unreadable("moov") }
        if places.last?.start == moov.start { try file.truncate(atOffset: moov.start) } else {
            // Something follows it: the old header stays as unused space.
            try file.seek(toOffset: moov.start + 4)
            try file.write(contentsOf: Data("free".utf8))
        }
        let header = self.header
        if let sound {
            guard let old = track(.sound), let new = sound.track(.sound), try sound.timescale == timescale, let at = header.boxes.firstIndex(where: { $0 === old }) else { throw Trouble.unreadable("soun") }
            let source = try FileHandle(forReadingFrom: sound.url)
            defer { try? source.close() }
            // Each piece of the sound's file moves by as much as its box does.
            var moves: [(range: Range<UInt64>, by: Int64)] = []
            for place in sound.places where place.kind == "mdat" {
                let to = try file.seekToEnd()
                moves.append((place.start..<(place.start + place.size), Int64(to) - Int64(place.start)))
                try source.seek(toOffset: place.start)
                var left = place.size
                while left > 0 {
                    guard let piece = try source.read(upToCount: Int(min(left, 4 << 20))), !piece.isEmpty else { throw Trouble.unreadable("mdat") }
                    try file.write(contentsOf: piece)
                    left -= UInt64(piece.count)
                }
            }
            try new.moveChunks(moves)
            try new.find("tkhd").setField(.trackID, old.find("tkhd").field(.trackID))
            header.boxes[at] = new
            let movie = try header.find("mvhd")
            try movie.setField(.duration, max(movie.field(.duration), new.find("tkhd").field(.trackDuration)))
        }
        try file.seekToEnd()
        try file.write(contentsOf: header.data)
        try file.synchronize()
    }
}

extension MovieFile.Box {
    enum Field { case timescale, duration, trackID, trackDuration }

    /// Where a number stands in `mvhd`, `mdhd` or `tkhd`, and how long it is; the first byte says which of two layouts.
    private func place(_ field: Field) throws -> (Int, Int) {
        let wide = bytes.first == 1
        let place = switch field {
        case .timescale: (wide ? 20 : 12, 4)
        case .duration: (wide ? 24 : 16, wide ? 8 : 4)
        case .trackID: (wide ? 20 : 12, 4)
        case .trackDuration: (wide ? 28 : 20, wide ? 8 : 4)
        }
        guard bytes.count >= place.0 + place.1 else { throw MovieFile.Trouble.unreadable(kind) }
        return place
    }

    func field(_ field: Field) throws -> UInt64 {
        let (at, size) = try place(field)
        return bytes.number(at, size)
    }

    func setField(_ field: Field, _ value: UInt64) throws {
        let (at, size) = try place(field)
        guard size == 8 || value < 1 << 32 else { throw MovieFile.Trouble.unreadable(kind) }
        bytes.setNumber(value, at, size)
    }

    /// The media's bytes have moved: every place in the track's list of chunks moves with them.
    func moveChunks(_ moves: [(range: Range<UInt64>, by: Int64)]) throws {
        let table = try find("mdia", "minf", "stbl"), wide = table.boxes.contains { $0.kind == "co64" }
        guard let at = table.boxes.firstIndex(where: { $0.kind == (wide ? "co64" : "stco") }) else { throw MovieFile.Trouble.unreadable("stco") }
        let old = table.boxes[at].bytes, size = wide ? 8 : 4, count = Int(old.number(4, 4))
        guard old.count >= 8 + count * size else { throw MovieFile.Trouble.unreadable("stco") }
        // Always the wide kind: the sound comes after the pictures, which may be more than 4 GB.
        var new = Data(count: 8 + count * 8)
        new.setNumber(UInt64(count), 4, 4)
        for index in 0..<count {
            let place = old.number(8 + index * size, size)
            guard let move = moves.first(where: { $0.range.contains(place) }) else { throw MovieFile.Trouble.unreadable("stco") }
            new.setNumber(UInt64(Int64(place) + move.by), 8 + index * 8, 8)
        }
        table.boxes[at] = MovieFile.Box("co64", bytes: new)
    }
}

/// Numbers in these files have their largest byte first.
extension Data {
    func number(_ at: Int, _ size: Int) -> UInt64 { self[(startIndex + at)..<(startIndex + at + size)].reduce(0) { $0 << 8 | UInt64($1) } }

    mutating func setNumber(_ value: UInt64, _ at: Int, _ size: Int) {
        for index in 0..<size { self[startIndex + at + index] = UInt8(truncatingIfNeeded: value >> UInt64(8 * (size - 1 - index))) }
    }
}
