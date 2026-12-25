import AppKit
import KesitCore

/// Turns captured pixels into files in a helper process: the PNG, its small picture and the clipboard.
enum PictureProcess {
    /// The pixels to pass: part of a captured screen, in whole pixels from the top left.
    struct Piece: @unchecked Sendable {
        let screen: FrozenScreen
        let rect: CGRect
        let scale: CGFloat
    }

    /// Writes the PNG and its small picture, and puts the PNG on the clipboard if one is named.
    static func write(_ piece: Piece, to file: URL, small: URL, clipboard: String?) async -> Bool {
        let arguments = ["-Yaz", "\(Int(piece.rect.width))", "\(Int(piece.rect.height))", "\(piece.scale)", file.path, small.path] + (clipboard.map { [$0] } ?? [])
        return await HelperProcess.run(arguments, piece: piece)?.code == 0
    }

    /// The short-lived copy's whole work. Called before the app sets anything else up.
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.count >= 7, arguments[1] == "-Yaz" else { return }
        guard let width = Int(arguments[2]), let height = Int(arguments[3]), let scale = Double(arguments[4]) else { exit(2) }
        let image = HelperProcess.pictureFromInput(width: width, height: height)
        let file = URL(fileURLWithPath: arguments[5])
        guard PNG.write(image, scale: scale, to: file) else { exit(6) }
        // The clipboard first: it is what the person waits for.
        if arguments.count > 7, !Clipboard.put(file, on: NSPasteboard(name: .init(arguments[7]))) { exit(7) }
        if let small = PNG.thumbnail(image, side: Thumbnails.side) { _ = PNG.write(small, scale: 1, to: URL(fileURLWithPath: arguments[6])) }
        exit(0)
    }
}
