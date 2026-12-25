import AppKit
import KesitCore
import KesitText

/// Reads the text in a capture and puts it on the clipboard, in a helper process: macOS's recognizer takes hundreds of
/// megabytes while it works. Nothing leaves the Mac, and the picture isn't kept.
enum TextProcess {
    enum Source: Sendable {
        case piece(PictureProcess.Piece)
        case file(URL)
    }

    /// What was put on the clipboard. Nothing was if there are no lines and no links.
    struct Answer: Codable, Sendable {
        var lines: Int
        var links: [String]
        /// The first lines, for the preview.
        var start: String
        /// Something else was copied while the reading went on: that is newer, and stays.
        var isLate = false
    }

    /// A reader that has everything loaded and waits for a picture. Loading takes most of a second, which passes while
    /// the person is still choosing the area.
    @MainActor
    static func prepare(clipboard: String) -> HelperProcess.Running? { HelperProcess.Running(["-Oku", clipboard], takesPicture: true) }

    private static let prepared = "okumaHazir"

    /// The first reading after an installation takes macOS up to seventeen seconds: it makes its model ready for this
    /// very app. Once per version of Kesit and of macOS that is done ahead, quietly.
    @MainActor
    static func readyOnce() async {
        let now = "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "") \(ProcessInfo.processInfo.operatingSystemVersionString)"
        guard UserDefaults.standard.string(forKey: prepared) != now else { return }
        let outcome = await prepare(clipboard: "com.kend.kesit.bos")?.finish(nil, limit: 120)
        // It ends without a picture, as told; anything else means it didn't get that far.
        if outcome?.code == noPicture { UserDefaults.standard.set(now, forKey: prepared) }
        Log.app.notice("Text reader made ready: \(outcome?.code ?? -1)")
    }

    /// How `HelperProcess.input` ends a helper whose input closes.
    private static let noPicture: Int32 = 4

    private struct Header {
        var width: Int64
        var height: Int64
        var scale: Double
        var change: Int64
    }

    /// `change` is the clipboard's count when the text was asked for.
    static func read(_ source: Source, clipboard: String, change: Int, with ready: HelperProcess.Running? = nil) async -> Answer? {
        let outcome: HelperProcess.Outcome?
        switch source {
        case let .piece(piece):
            let helper = if let ready { ready } else { await prepare(clipboard: clipboard) }
            var header = Header(width: Int64(piece.rect.width), height: Int64(piece.rect.height), scale: piece.scale, change: Int64(change))
            outcome = await helper?.finish(piece, header: withUnsafeBytes(of: &header) { Data($0) }, limit: 60)
        case let .file(file): outcome = await HelperProcess.run(["-Oku", clipboard, file.path, "\(change)"], limit: 60)
        }
        guard let outcome, outcome.code == 0 else {
            Log.app.error("Text process ended with \(outcome?.code ?? -1)")
            return nil
        }
        return try? JSONDecoder().decode(Answer.self, from: outcome.output)
    }

    /// The short-lived copy's whole work. Called before the app sets anything else up.
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.count >= 3, arguments[1] == "-Oku" else { return }
        let image: CGImage, scale: CGFloat, change: Int
        if arguments.count == 3 {
            TextReader.prepare()
            let header = HelperProcess.input(MemoryLayout<Header>.size).load(as: Header.self)
            (image, scale, change) = (HelperProcess.pictureFromInput(width: Int(header.width), height: Int(header.height)), header.scale, Int(header.change))
        } else {
            guard let picture = PNG.read(URL(fileURLWithPath: arguments[3])) else { HelperProcess.end(5) }
            (image, scale, change) = (picture.image, picture.scale, arguments.count > 4 ? Int(arguments[4]) ?? 0 : 0)
        }
        guard let read = try? TextReader.read(image, scale: scale) else { HelperProcess.end(6) }
        let pasteboard = NSPasteboard(name: .init(arguments[2])), isLate = pasteboard.changeCount != change
        if !read.text.isEmpty, !isLate {
            pasteboard.clearContents()
            guard pasteboard.setString(read.text, forType: .string) else { HelperProcess.end(7) }
        }
        let start = read.text.split(separator: "\n", omittingEmptySubsequences: true).prefix(7).map { $0.prefix(80) }.joined(separator: "\n")
        guard let answer = try? JSONEncoder().encode(Answer(lines: read.lines, links: read.links.prefix(5).map { String($0.prefix(2000)) }, start: start, isLate: isLate && !read.text.isEmpty)) else { HelperProcess.end(8) }
        try? FileHandle.standardOutput.write(contentsOf: answer)
        HelperProcess.end(0)
    }
}
