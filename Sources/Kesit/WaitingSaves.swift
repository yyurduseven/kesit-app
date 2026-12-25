import AppKit
import KesitCore

/// Goes on trying to save the captures that could not be saved: once a minute while there are any, when a disk comes back,
/// when Settings closes, and at launch. The person hears of it once, when it begins; after that the menu says how many
/// still wait.
@MainActor
final class WaitingSaves {
    static let pause: TimeInterval = 60

    private let recents: () -> RecentCaptures
    private let folder: () -> URL
    /// The person has one of the captures in front of them; its file must not move away now.
    private let isInUse: () -> Bool
    private var timer: Timer?
    private var isTrying = false
    private var isTold = false

    init(recents: @escaping () -> RecentCaptures, folder: @escaping () -> URL, isInUse: @escaping () -> Bool) {
        (self.recents, self.folder, self.isInUse) = (recents, folder, isInUse)
    }

    var count: Int { recents().waitingFiles().count }
    /// Nothing is left running when nothing waits.
    var isWatching: Bool { timer != nil }

    /// One more waits. True when the person hasn't been told yet that captures do.
    func added() -> Bool {
        defer { isTold = true }
        keepTrying()
        return !isTold
    }

    /// Looks whether something waits from an earlier run, whose person was told then, and tries at once.
    func begin() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tryAgain() }
        }
        guard count > 0 else { return }
        isTold = true
        keepTrying()
        tryAgain()
    }

    func tryAgain() { Task { await tryNow() } }

    /// How many are in the person's folder now; nil when this is not the moment to try.
    @discardableResult
    func tryNow() async -> Int? {
        guard !isTrying, !isInUse() else { return nil }
        guard count > 0 else {
            rest()
            return 0
        }
        isTrying = true
        defer { isTrying = false }
        let recents = recents(), folder = folder()
        // A disk that sleeps or a server that is away takes its time to say so.
        let moves = await Task.detached(priority: .utility) { recents.saveWaiting(into: folder) }.value
        recents.noteSaved(moves)
        let left = recents.waitingFiles().count
        if !moves.isEmpty { Log.app.notice("Saved later: \(moves.count) captures, \(left) still wait") }
        if left == 0 { rest() } else { keepTrying() }
        return moves.count
    }

    /// Nothing waits any more. Should it begin again, the person hears of it again.
    private func rest() {
        timer?.invalidate()
        timer = nil
        isTold = false
    }

    private func keepTrying() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.pause, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tryAgain() } }
        timer.tolerance = Self.pause / 6
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
