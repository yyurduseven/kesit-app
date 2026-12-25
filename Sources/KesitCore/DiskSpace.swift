import Foundation

/// How much room a disk has for a recording. An MP4 gets its index when it is closed, and one that can't get it never opens
/// again: so a recording begins only with room to spare and ends while there still is some.
public struct DiskSpace: Equatable, Sendable {
    /// What macOS can make free for something the person wants, caches included, in bytes.
    public var usable: Int64
    /// What is free at this moment.
    public var free: Int64

    /// To begin: about ten minutes of the largest screen, or two of a film's recording.
    public static let toBegin: Int64 = 2_000_000_000
    /// To go on: half a minute of a film's recording, three times as long as it takes until somebody looks again.
    public static let toGoOn: Int64 = 500_000_000
    /// Below this no promise of macOS's counts: it may take longer to make room than the recording needs to fill it.
    static let least: Int64 = 200_000_000

    public init(usable: Int64, free: Int64) { (self.usable, self.free) = (usable, free) }

    /// Of the disk a file or folder is on, also one that isn't there yet. Nil when the disk doesn't tell, as some servers.
    public init?(at url: URL) {
        var place = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: place.path), place.path != "/" { place.deleteLastPathComponent() }
        // Asked anew each time: a URL remembers its answers.
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? URL(fileURLWithPath: place.path).resourceValues(forKeys: keys), let free = values.volumeAvailableCapacity else { return nil }
        let usable = values.volumeAvailableCapacityForImportantUsage ?? 0
        guard free > 0 || usable > 0 else { return nil }
        // Disks that aren't Apple's own answer the first question with zero.
        self.init(usable: usable > 0 ? usable : Int64(free), free: Int64(free))
    }

    public var isEnoughToBegin: Bool { usable >= Self.toBegin && free >= Self.toGoOn }
    public var isEnoughToGoOn: Bool { usable >= Self.toGoOn && free >= Self.least }

    /// What the person is told, which is the smaller of the two.
    public var shown: Int64 { min(usable, free) }
}
