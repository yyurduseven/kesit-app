import AppKit
import os

/// Where the time between the shortcut and the selection goes, step by step. It costs nothing worth measuring, so it is
/// always on: a slow selection in daily use says itself which step was slow
/// (`log show --predicate 'subsystem == "com.kend.kesit"'`), and Instruments shows the same steps as signposts.
struct SelectionTiming: Sendable {
    enum Step: String, CaseIterable, Sendable {
        /// From the key press, as macOS stamped it, to Kesit's code.
        case key
        /// Until the capture is asked for: the overlay object, the task, and the list of displays if it is out of date.
        case ask
        /// macOS takes the picture; until it calls back, on a thread of its own.
        case picture
        /// Back to the main thread, which may be busy.
        case back
        /// The window and its layers.
        case window
        /// Handing them to the window server.
        case show
    }

    static let signposter = OSSignposter(subsystem: "com.kend.kesit", category: "selection")

    private(set) var milliseconds: [Step: Double] = [:]
    private var last: ContinuousClock.Instant
    /// Whether the displays had to be listed anew.
    var hasListed = false

    init(began: ContinuousClock.Instant = .now, key: Double = 0) {
        last = began
        milliseconds[.key] = key
    }

    /// The step that ends now, or ended at `moment`.
    mutating func end(_ step: Step, at moment: ContinuousClock.Instant = .now) {
        milliseconds[step, default: 0] += last.duration(to: moment).milliseconds
        last = moment
        Self.signposter.emitEvent("adım", "\(step.rawValue, privacy: .public)")
    }

    var total: Double { milliseconds.values.reduce(0, +) }

    /// "tuş 2, istek 1, görüntü 41, dönüş 0, pencere 6, çizim 3"
    var text: String {
        let names: [Step: String] = [.key: "tuş", .ask: "istek", .picture: "görüntü", .back: "dönüş", .window: "pencere", .show: "çizim"]
        return Step.allCases.map { "\(names[$0] ?? "") \(Int((milliseconds[$0] ?? 0).rounded()))" }.joined(separator: ", ") + (hasListed ? " (ekranlar yeniden listelendi)" : "")
    }
}

/// How much of the processor was free since the last look.
struct ProcessorLoad {
    private var last = Self.ticks()

    /// 0…1.
    mutating func idle() -> Double {
        let now = Self.ticks(), all = zip(now, last).map { Double($0 &- $1) }
        last = now
        let sum = all.reduce(0, +)
        return sum > 0 ? all[Int(CPU_STATE_IDLE)] / sum : 1
    }

    private static func ticks() -> [UInt32] {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
    }
}
