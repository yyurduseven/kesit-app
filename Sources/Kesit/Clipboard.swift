import AppKit

/// Puts a picture's file on the clipboard. macOS copies what it is given into the memory of the process that gives it
/// and leaves it there (15 MB for a full screen's PNG), so a helper process does it. The clipboard itself is macOS's:
/// the picture stays after that process ends.
enum Clipboard {
    /// False when nothing was copied; the clipboard is then as it was.
    @MainActor
    static func copy(_ file: URL, to pasteboard: NSPasteboard) async -> Bool {
        let outcome = await HelperProcess.run(["-Kopyala", file.path, pasteboard.name.rawValue])
        if outcome?.code == 0 { return true }
        Log.app.error("Clipboard process ended with \(outcome?.code ?? -1)")
        // The copy matters more than the memory.
        return put(file, on: pasteboard)
    }

    /// The short-lived copy's whole work. Called before the app sets anything else up.
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.count == 4, arguments[1] == "-Kopyala" else { return }
        exit(put(URL(fileURLWithPath: arguments[2]), on: NSPasteboard(name: .init(arguments[3]))) ? 0 : 1)
    }

    /// The file is read before the clipboard is emptied: what was on it stays when the file can't be read.
    static func put(_ file: URL, on pasteboard: NSPasteboard) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe), !data.isEmpty else { return false }
        return put(data, on: pasteboard)
    }

    static func put(_ png: Data, on pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setData(png, forType: .png)
    }

    /// A video goes there as a link to its file, which has to be there.
    static func link(_ file: URL, on pasteboard: NSPasteboard) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([file as NSURL])
    }
}
