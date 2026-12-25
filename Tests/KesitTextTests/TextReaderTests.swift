import AppKit
import CoreImage
import Testing
@testable import KesitCore
@testable import KesitText

/// Reads pictures made here with macOS's own recognizer. Nothing comes from anyone's screen.
@Suite struct TextReaderTests {
    static let texts = [
        "Iğdır'da ılık bir kış sabahı, İstanbul'a giden şoför çayını içti.",
        "Ağaçların gölgesinde düşünceli küçük bir çocuk ışığa baktı.",
        "Şişli ÖĞRETMENEVİ: GİRİŞ ÜCRETSİZ, ÇIKIŞ SAĞDAN",
        "Größenmaß überprüfen: Straße, Fußgänger, Äpfel und Öl",
        "The quick brown fox jumps over the lazy dog (v2.4.1).",
        "Toplam 1.250,00 TL, KDV %20, sipariş no 48213",
    ]

    /// Lines at given places, as on a display of `scale` pixels per point.
    static func picture(width: Int, height: Int, scale: CGFloat, dark: Bool = false, font: NSFont, code: String? = nil, _ lines: [(String, CGFloat, CGFloat)]) -> CGImage {
        let context = CGContext(data: nil, width: Int(CGFloat(width) * scale), height: Int(CGFloat(height) * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: dark ? 0.12 : 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (text, x, y) in lines {
            (text as NSString).draw(at: CGPoint(x: x, y: CGFloat(height) - y - font.pointSize * 1.3), withAttributes: [.font: font, .foregroundColor: NSColor(white: dark ? 0.9 : 0.1, alpha: 1)])
        }
        NSGraphicsContext.restoreGraphicsState()
        if let code, let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(code.utf8), "inputCorrectionLevel": "M"]), let output = filter.outputImage,
           let drawn = CIContext().createCGImage(output, from: output.extent) {
            context.interpolationQuality = .none
            context.draw(drawn, in: CGRect(x: CGFloat(width) - 150, y: 20, width: 130, height: 130))
        }
        return context.makeImage()!
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var last = row[0]
            row[0] = i + 1
            for j in b.indices {
                let keep = row[j + 1]
                row[j + 1] = min(row[j + 1] + 1, row[j] + 1, last + (a[i] == b[j] ? 0 : 1))
                last = keep
            }
        }
        return row[b.count]
    }

    /// Vision waits inside for threads of its own. On Swift's own few threads several at once wait for each other forever,
    /// so every reading here goes through this queue.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        return queue
    }()

    private static func onQueue<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { done in queue.addOperation { done.resume(with: Result(catching: work)) } }
    }

    private struct Score: Sendable {
        var letters = 0, wrong = 0, special = 0, specialWrong = 0
        var misread: [String] = []
    }

    private static let fonts = [("", 13.0), ("", 11.0), ("Times New Roman", 14.0), ("Menlo", 12.0)]

    private static func score(font: (String, Double), scale: CGFloat, dark: Bool, corrects: Bool) throws -> Score {
        var score = Score()
        let font = NSFont(name: font.0, size: font.1) ?? .systemFont(ofSize: font.1)
        let image = picture(width: 640, height: 200, scale: scale, dark: dark, font: font, texts.enumerated().map { ($1, 16, 10 + CGFloat($0) * 30) })
        let read = try TextReader.read(image, scale: scale, corrects: corrects).text.split(separator: "\n").map(String.init)
        for (index, text) in texts.enumerated() {
            let got = index < read.count ? read[index].trimmingCharacters(in: .whitespaces) : ""
            score.letters += text.count
            let faults = distance(Array(text), Array(got))
            score.wrong += faults
            if faults > 0 { score.misread.append("\(text) → \(got)") }
            for letter in "ıİşŞğĞçÇöÖüÜ" {
                let count = text.filter { $0 == letter }.count
                score.special += count
                score.specialWrong += max(0, count - got.filter { $0 == letter }.count)
            }
        }
        return score
    }

    /// How much is read right: four fonts, two kinds of display, light and dark, side by side.
    @Test func turkishGermanAndEnglishAreReadAlmostWithoutFault() async throws {
        // KESIT_DUZELTMESIZ=1 measures without macOS's language correction.
        let corrects = ProcessInfo.processInfo.environment["KESIT_DUZELTMESIZ"] == nil, began = ContinuousClock.now
        var total = Score()
        try await withThrowingTaskGroup(of: Score.self) { group in
            for font in Self.fonts { for scale in [1.0, 2.0] { for dark in [false, true] {
                group.addTask { try await Self.onQueue { try Self.score(font: font, scale: scale, dark: dark, corrects: corrects) } }
            } } }
            for try await score in group {
                total.letters += score.letters
                total.wrong += score.wrong
                total.special += score.special
                total.specialWrong += score.specialWrong
                total.misread += score.misread
            }
        }
        let right = 100 - Double(total.wrong) / Double(total.letters) * 100, specialRight = 100 - Double(total.specialWrong) / Double(total.special) * 100
        print(String(format: "OKUMA: harflerin %%%.2f'i, Türkçe harflerin %%%.2f'i doğru (%d harf, %d Türkçe harf)", right, specialRight, total.letters, total.special), began.duration(to: .now))
        for fault in total.misread.sorted() { print("OKUMA: \(fault)") }
        #expect(right > 98.5 && specialRight > 98)
    }

    @Test func tablesAndColumnsComeOutInOrder() async throws {
        let font = NSFont.systemFont(ofSize: 14)
        let table = Self.picture(width: 560, height: 150, scale: 2, font: font, [
            ("Ürün", 20, 10), ("Adet", 260, 10), ("Fiyat", 400, 10), ("Çizgili defter", 20, 40), ("12", 260, 40), ("540,00", 400, 40),
            ("Kurşun kalem", 20, 70), ("30", 260, 70), ("225,50", 400, 70), ("Silgi", 20, 100), ("8", 260, 100), ("96,00", 400, 100),
        ])
        #expect(try await Self.onQueue { try TextReader.read(table, scale: 2) }.text == "Ürün\tAdet\tFiyat\nÇizgili defter\t12\t540,00\nKurşun kalem\t30\t225,50\nSilgi\t8\t96,00")

        let left = ["Sabah erkenden yola çıktık ve", "deniz kıyısında uzun bir süre", "durup kahvaltı ettik. Hava", "serindi ama güneş vardı."]
        let right = ["Öğleden sonra köye vardık ve", "çay bahçesinde oturduk, sonra", "akşama kadar sohbet edip", "eski günleri konuştuk."]
        let columns = Self.picture(width: 620, height: 140, scale: 2, font: font,
                                   left.enumerated().map { ($1, 20, 10 + CGFloat($0) * 24) } + right.enumerated().map { ($1, 330, 10 + CGFloat($0) * 24) })
        #expect(try await Self.onQueue { try TextReader.read(columns, scale: 2) }.text == left.joined(separator: "\n") + "\n\n" + right.joined(separator: "\n"))
    }

    static let code = ["func selam(ad: String) {", "    let yazi = oku(ad)", "    if yazi.isEmpty {", "        return", "    }", "    yazdir(yazi)", "}"]

    /// The recognizer gives line numbers and comments in a column of their own as pieces of their own, and puts a space into
    /// "yazi.isEmpty". Neither may cost the code its indentation.
    @Test func codeKeepsItsIndentation() async throws {
        let font = NSFont(name: "Menlo", size: 13)!, indents = [0, 4, 4, 8, 4, 4, 0]
        func read(_ lines: [(String, CGFloat, CGFloat)]) async throws -> [Substring] {
            let image = Self.picture(width: 620, height: 180, scale: 2, font: font, lines)
            return try await Self.onQueue { try TextReader.read(image, scale: 2) }.text.split(separator: "\n")
        }
        func indentation(_ line: Substring) -> Int { line.prefix { $0 == " " }.count }
        let numbered = try await read(Self.code.enumerated().flatMap { [("\($0 + 1)", 16, 8 + CGFloat($0) * 22), ($1, 52, 8 + CGFloat($0) * 22)] })
        #expect(numbered.map { $0.prefix { $0 != "\t" } } == ["1", "2", "3", "4", "5", "6", "7"])
        #expect(numbered.map { indentation($0.drop { $0 != "\t" }.dropFirst()) } == indents, "\(numbered)")
        let noted = try await read(Self.code.enumerated().map { ($1, 16, 8 + CGFloat($0) * 22) } + [("// dosyadan", 330, 30), ("// boşsa bitti", 330, 52)])
        #expect(noted.map(indentation) == indents, "\(noted)")
        #expect(noted[1].hasSuffix("\t// dosyadan") && noted[2].hasSuffix("\t// boşsa bitti"), "\(noted)")
    }

    @Test func columnsThatDoNotStandLevelComeOneAfterTheOther() async throws {
        let left = ["Sabah erkenden yola çıktık ve", "deniz kıyısında uzun bir süre", "durup kahvaltı ettik. Hava", "serindi ama güneş vardı."]
        let right = ["Öğleden sonra köye vardık ve", "çay bahçesinde oturduk, sonra", "akşama kadar sohbet edip", "eski günleri konuştuk."]
        let columns = Self.picture(width: 620, height: 150, scale: 2, font: .systemFont(ofSize: 14),
                                   left.enumerated().map { ($1, 20, 10 + CGFloat($0) * 24) } + right.enumerated().map { ($1, 330, 22 + CGFloat($0) * 24) })
        #expect(try await Self.onQueue { try TextReader.read(columns, scale: 2) }.text == left.joined(separator: "\n") + "\n\n" + right.joined(separator: "\n"))
    }

    @Test func aCodeGivesItsLink() async throws {
        let link = "https://example.com/menü?masa=12"
        let image = Self.picture(width: 460, height: 180, scale: 2, font: .systemFont(ofSize: 15), code: link, [("Menü için okutun", 20, 60)])
        let read = try await Self.onQueue { try TextReader.read(image, scale: 2) }
        #expect(read.links == [link] && read.lines == 1)
        #expect(read.text == "Menü için okutun\n" + link)
    }

    // MARK: The languages of the Mac

    private static let known = ["en-US", "fr-FR", "de-DE", "pt-BR", "zh-Hans", "zh-Hant", "ko-KR", "ja-JP", "ru-RU", "ro-RO", "tr-TR"]

    @Test func readsTheLanguagesOfTheMacFirst() {
        func codes(_ preferred: String...) -> [String] { ReadingLanguages(preferred: preferred, supported: Self.known).codes }
        #expect(codes("en-US", "de-DE") == ["en-US", "de-DE", "tr-TR"])
        #expect(codes("tr") == ["tr-TR", "de-DE", "en-US"])
        #expect(codes("en-GB", "fr-CA") == ["en-US", "fr-FR", "tr-TR", "de-DE"])
        #expect(codes("zh-Hans-CN") == ["zh-Hans", "tr-TR", "de-DE", "en-US"] && codes("zh-HK").first == "zh-Hant" && codes("pt-PT").first == "pt-BR")
        // One it doesn't know leaves the rest as it is.
        #expect(codes("fi-FI") == ["tr-TR", "de-DE", "en-US"])
        #expect(ReadingLanguages(preferred: ["en-US", "ja-JP"], supported: Self.known).needsDetection && !ReadingLanguages(preferred: ["ru-RU"], supported: Self.known).needsDetection)
    }

    /// Japanese behind English came out as nothing until macOS was told to look for the language itself; and what a Japanese
    /// Mac reads of English and Turkish has to stay as good.
    @Test func readsJapaneseBesideTheOthers() async throws {
        let languages = ReadingLanguages(preferred: ["en-US", "ja-JP"], supported: TextReader.supported), font = NSFont.systemFont(ofSize: 16)
        for text in ["今日は天気がいいので散歩に行きましょう。", "The quick brown fox jumps over the lazy dog.", "Işıl'ın çayı soğudu, güneş battı."] {
            let image = Self.picture(width: 460, height: 60, scale: 2, font: font, [(text, 16, 18)])
            #expect(try await Self.onQueue { try TextReader.read(image, scale: 2, corrects: true, languages: languages) }.text == text)
        }
    }

    /// Romanian has a ș of its own, which is taken for a misread Turkish ş only where nobody reads Romanian.
    @Test func leavesRomanianAsItIs() async throws {
        let languages = ReadingLanguages(preferred: ["ro-RO"], supported: TextReader.supported), text = "Orașul Iași este foarte frumos"
        let image = Self.picture(width: 460, height: 60, scale: 2, font: .systemFont(ofSize: 16), [(text, 16, 18)])
        let read = try await Self.onQueue { try TextReader.read(image, scale: 2, corrects: true, languages: languages) }.text
        #expect(languages.isRomanian && read.contains("foarte frumos") && !read.contains { "ıİğĞ".contains($0) })
    }

    @Test func aPictureWithoutTextSaysNothing() async throws {
        let image = Self.picture(width: 300, height: 200, scale: 1, font: .systemFont(ofSize: 12), [])
        #expect(try await Self.onQueue { try TextReader.read(image, scale: 1) } == ReadText(text: "", lines: 0, links: []))
    }
}
