import CoreGraphics
import Foundation

/// Puts recognized pieces of text back in reading order. Columns of running text come one after the other; tables keep a
/// row on one line with tabs between the cells, so they paste into a spreadsheet as cells.
public enum TextLayout {
    public struct Piece: Equatable, Sendable {
        public var text: String
        /// In pixels, from the top left.
        public var box: CGRect

        public init(_ text: String, _ box: CGRect) {
            self.text = text
            self.box = box
        }
    }

    public static func arrange(_ pieces: [Piece]) -> String {
        let rows = rows(of: pieces.filter { !$0.text.allSatisfy(\.isWhitespace) && $0.box.height > 0 }), page = Page(rows)
        var text = "", last: CGRect?
        func add(_ part: String, _ rows: [Row]) {
            let area = rows.joined().map(\.box).reduce(CGRect.null) { $0.union($1) }
            if let last {
                // An empty line where the picture has one.
                let height = median(rows.joined().map(\.box.height))
                text += area.minY - last.maxY > height * 0.9 ? "\n\n" : "\n"
            }
            text += part
            last = area
        }
        var next = 0
        while next < rows.count {
            let pair = pair(in: rows, from: next), end = pair?.range.lowerBound ?? rows.count
            for block in blocks(of: Array(rows[next..<end])) { add(write(block, on: page), block.rows) }
            if let pair { add(lines(pair.left) + "\n\n" + lines(pair.right), Array(rows[pair.range])) }
            next = pair?.range.upperBound ?? rows.count
        }
        return text
    }

    /// What all of a picture's text has in common. If every letter is as wide as the next, it is code or a terminal.
    private struct Page {
        let letter: CGFloat?
        let pieces: [Piece]

        init(_ rows: [Row]) {
            pieces = Array(rows.joined())
            letter = TextLayout.letterWidth(pieces)
        }

        /// Where the text begins that stands right of a place.
        func left(after x: CGFloat = -.greatestFiniteMagnitude) -> CGFloat { pieces.map(\.box.minX).filter { $0 >= x }.min() ?? 0 }
    }

    /// Lines with something on them.
    public static func lineCount(_ text: String) -> Int { text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.count }

    // MARK: Rows

    typealias Row = [Piece]

    /// Pieces that stand side by side, left to right; rows from the top down.
    static func rows(of pieces: [Piece]) -> [Row] {
        var rows: [(top: CGFloat, bottom: CGFloat, pieces: Row)] = []
        for piece in pieces.sorted(by: { $0.box.midY < $1.box.midY }) {
            let place = rows.indices.last { index in
                let shared = min(rows[index].bottom, piece.box.maxY) - max(rows[index].top, piece.box.minY)
                return shared > 0.5 * min(rows[index].bottom - rows[index].top, piece.box.height)
            }
            if let place {
                rows[place].pieces.append(piece)
                // The row's height stays that of its first piece's kind, or a tall neighbor would swallow the next row.
                let count = CGFloat(rows[place].pieces.count)
                rows[place].top += (piece.box.minY - rows[place].top) / count
                rows[place].bottom += (piece.box.maxY - rows[place].bottom) / count
            } else {
                rows.append((piece.box.minY, piece.box.maxY, [piece]))
            }
        }
        return rows.sorted { $0.top < $1.top }.map { $0.pieces.sorted { $0.box.minX < $1.box.minX } }
    }

    // MARK: Two texts side by side

    struct Pair {
        var range: Range<Int>
        var left: [Row]
        var right: [Row]
    }

    /// Two columns of running text whose lines don't stand level, as a page beside a sidebar: each line is a row of its own
    /// then, and read from the top down the two texts would come line by line in turn. The sign is two rows that share some
    /// height but stand apart; from there the space between them is followed up and down. Labels with a value beside them
    /// and the two sides of a chat look alike at first, but they are not two unbroken texts.
    static func pair(in rows: [Row], from first: Int) -> Pair? {
        guard rows.count - first >= 6 else { return nil }
        let height = median(rows.joined().map(\.box.height)), least = 1.2 * height
        var place = first
        while place + 1 < rows.count {
            defer { place += 1 }
            let a = area(rows[place]), b = area(rows[place + 1])
            guard min(a.maxY, b.maxY) > max(a.minY, b.minY), max(a.minX, b.minX) - min(a.maxX, b.maxX) >= least else { continue }
            var pair = Pair(range: place..<place + 1, left: [], right: []), space = min(a.maxX, b.maxX)...max(a.minX, b.minX)
            /// Takes a row in if it leaves the space free and goes on with the text on its side.
            func take(_ row: Row, above: Bool) -> Bool {
                let middle = (space.lowerBound + space.upperBound) / 2, left = row.filter { $0.box.midX < middle }, right = row.filter { $0.box.midX >= middle }
                let low = max(space.lowerBound, left.map(\.box.maxX).max() ?? -.infinity), high = min(space.upperBound, right.map(\.box.minX).min() ?? .infinity)
                func goesOn(_ part: Row, _ side: [Row]) -> Bool {
                    guard !part.isEmpty, let near = above ? side.first : side.last else { return true }
                    return (above ? area(near).minY - area(part).maxY : area(part).minY - area(near).maxY) <= 2 * height
                }
                guard high - low >= 0.6 * least, goesOn(left, pair.left), goesOn(right, pair.right) else { return false }
                space = low...high
                if !left.isEmpty { pair.left.insert(left, at: above ? 0 : pair.left.count) }
                if !right.isEmpty { pair.right.insert(right, at: above ? 0 : pair.right.count) }
                return true
            }
            guard take(rows[place], above: false) else { continue }
            while pair.range.upperBound < rows.count, take(rows[pair.range.upperBound], above: false) { pair.range = pair.range.lowerBound..<pair.range.upperBound + 1 }
            while pair.range.lowerBound > first, take(rows[pair.range.lowerBound - 1], above: true) { pair.range = pair.range.lowerBound - 1..<pair.range.upperBound }
            if isRunningText(pair.left), isRunningText(pair.right) { return pair }
        }
        return nil
    }

    private static func area(_ row: Row) -> CGRect { row.map(\.box).reduce(CGRect.null) { $0.union($1) } }

    // MARK: Blocks

    struct Block {
        var rows: [Row]
        /// Empty strips from the block's top to its bottom, between its columns.
        var gutters: [ClosedRange<CGFloat>]
    }

    /// Consecutive rows that share their gutters. A heading across both columns ends a block, and so does the footer.
    static func blocks(of rows: [Row]) -> [Block] {
        let height = median(rows.joined().map(\.box.height)), least = 1.2 * height
        var blocks: [Block] = []
        for row in rows {
            let gaps = zip(row, row.dropFirst()).compactMap { a, b -> ClosedRange<CGFloat>? in b.box.minX - a.box.maxX >= least ? a.box.maxX...b.box.minX : nil }
            guard var block = blocks.last else {
                blocks.append(Block(rows: [row], gutters: gaps))
                continue
            }
            if block.gutters.isEmpty, gaps.isEmpty {
                blocks[blocks.count - 1].rows.append(row)
                continue
            }
            if !block.gutters.isEmpty {
                let free = [-CGFloat.greatestFiniteMagnitude...row[0].box.minX] + zip(row, row.dropFirst()).compactMap { $0.box.maxX < $1.box.minX ? $0.box.maxX...$1.box.minX : nil }
                    + [row[row.count - 1].box.maxX...CGFloat.greatestFiniteMagnitude]
                let shared = block.gutters.flatMap { gutter in
                    free.compactMap { space -> ClosedRange<CGFloat>? in
                        let low = max(gutter.lowerBound, space.lowerBound), high = min(gutter.upperBound, space.upperBound)
                        return high - low >= 0.6 * least ? low...high : nil
                    }
                }
                if !shared.isEmpty, isNear(row, block, height) {
                    block.rows.append(row)
                    block.gutters = shared
                    blocks[blocks.count - 1] = block
                    continue
                }
            }
            blocks.append(Block(rows: [row], gutters: gaps))
        }
        return blocks
    }

    /// Two tables one above the other, or a caption far below, are not one block even if their gutters meet.
    private static func isNear(_ row: Row, _ block: Block, _ height: CGFloat) -> Bool {
        guard let bottom = block.rows.last?.map(\.box.maxY).max(), let top = row.map(\.box.minY).min() else { return false }
        return top - bottom < 3.5 * height
    }

    // MARK: Writing

    private static func write(_ block: Block, on page: Page) -> String {
        guard !block.gutters.isEmpty else { return lines(block.rows, on: page) }
        let edges = block.gutters.map { ($0.lowerBound + $0.upperBound) / 2 }
        func column(_ piece: Piece) -> Int { edges.filter { $0 < piece.box.midX }.count }
        let cells = block.rows.map { row in (0...edges.count).map { index in row.filter { column($0) == index } } }

        if isRunningText(cells) {
            return (0...edges.count).map { index in lines(cells.compactMap { $0[index].isEmpty ? nil : $0[index] }) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        // Code beside its line numbers, or with comments standing in a column of their own, keeps its indentation.
        let code = page.letter == nil ? nil : (0...edges.count).first { index in !cells.allSatisfy { $0[index].allSatisfy(isNumber) } }
        let left = code.map { $0 == 0 ? page.left() : page.left(after: edges[$0 - 1]) } ?? 0
        return cells.map { row in
            var texts = row.map { $0.map(\.text).joined(separator: " ") }
            if let code, let letter = page.letter, let start = row[code].first?.box.minX { texts[code] = indentation(start - left, letter) + texts[code] }
            while texts.last?.isEmpty == true { texts.removeLast() }
            return texts.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    private static func isNumber(_ piece: Piece) -> Bool { piece.text.allSatisfy { $0.isNumber || ".,:%+- ".contains($0) } }
    private static func indentation(_ distance: CGFloat, _ letter: CGFloat) -> String { String(repeating: " ", count: max(0, Int((distance / letter).rounded()))) }

    private static func isRunningText(_ cells: [[Row]]) -> Bool {
        guard cells.count >= 3, let count = cells.first?.count else { return false }
        return (0..<count).filter { index in isRunningText(cells.map { $0[index] }.filter { !$0.isEmpty }) }.count >= 2
    }

    /// Lines of a column of prose are long and nearly all as wide as the column; table cells are short and uneven.
    private static func isRunningText(_ column: [Row]) -> Bool {
        guard column.count >= 3 else { return false }
        let widths = column.map { area($0).width }, letters = column.map { $0.reduce(0) { $0 + $1.text.count } }
        let full = widths.reduce(0, +) / CGFloat(widths.count) / max(widths.max() ?? 1, 1)
        return Double(letters.reduce(0, +)) / Double(letters.count) >= 18 && full >= 0.62
    }

    /// One column: a line for each row, an empty line where the picture leaves one, and the indentation of code. On a page of
    /// code that counts from the page's edge, or the lines before a comment would lose it.
    private static func lines(_ rows: [Row], on page: Page? = nil) -> String {
        let height = median(rows.joined().map(\.box.height)), letter = page?.letter ?? letterWidth(Array(rows.joined()))
        let left = page?.letter == nil ? rows.compactMap { $0.first?.box.minX }.min() ?? 0 : page?.left() ?? 0
        var text = ""
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let gap = (row.map(\.box.minY).min() ?? 0) - (rows[index - 1].map(\.box.maxY).max() ?? 0)
                text += gap > height * 0.9 ? "\n\n" : "\n"
            }
            if let letter, let start = row.first?.box.minX { text += indentation(start - left, letter) }
            text += row.map(\.text).joined(separator: " ")
        }
        return text
    }

    /// The width of a letter if all have the same, as in code; nil for ordinary text. One in five may be off a little: the
    /// recognizer puts a space into "yazi.isEmpty".
    private static func letterWidth(_ pieces: [Piece]) -> CGFloat? {
        let widths = pieces.filter { $0.text.count >= 6 }.map { $0.box.width / CGFloat($0.text.count) }
        guard widths.count >= 3 else { return nil }
        let middle = median(widths), off = widths.map { abs($0 - middle) / middle }
        return off.allSatisfy { $0 < 0.08 } && off.filter { $0 >= 0.05 }.count * 5 <= widths.count ? middle : nil
    }

    static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }
}
