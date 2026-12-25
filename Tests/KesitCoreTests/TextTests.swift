import CoreGraphics
import Testing
@testable import KesitCore

@Suite struct TextLayoutTests {
    /// A piece as the recognizer gives it: letters 8 wide, lines 16 high.
    private func piece(_ text: String, _ x: CGFloat, _ line: Int, pitch: CGFloat = 22, letter: CGFloat = 8) -> TextLayout.Piece {
        .init(text, CGRect(x: x, y: CGFloat(line) * pitch, width: CGFloat(text.count) * letter, height: 16))
    }

    @Test func linesComeFromTheTopDown() {
        #expect(TextLayout.arrange([piece("ikinci satır", 10, 1), piece("birinci", 10, 0), piece("üç", 10, 2)]) == "birinci\nikinci satır\nüç")
    }

    @Test func nearbyPiecesOfOneLineStayTogether() {
        #expect(TextLayout.arrange([piece("dünya", 70, 0), piece("Merhaba", 6, 0)]) == "Merhaba dünya")
    }

    @Test func paragraphsKeepTheirEmptyLine() {
        #expect(TextLayout.arrange([piece("bir", 0, 0), piece("iki", 0, 1), piece("üç", 0, 3)]) == "bir\niki\n\nüç")
    }

    @Test func tablesBecomeCells() {
        let pieces = [piece("Ürün", 0, 0), piece("Adet", 200, 0), piece("Fiyat", 300, 0),
                      piece("Defter", 0, 1), piece("2", 200, 1), piece("45,00", 300, 1),
                      piece("Kalem kutusu", 0, 2), piece("12", 200, 2), piece("180,50", 300, 2)]
        #expect(TextLayout.arrange(pieces.shuffled()) == "Ürün\tAdet\tFiyat\nDefter\t2\t45,00\nKalem kutusu\t12\t180,50")
    }

    @Test func anEmptyCellKeepsItsPlace() {
        let pieces = [piece("Ad", 0, 0), piece("Telefon", 150, 0), piece("Şehir", 300, 0), piece("Işıl", 0, 1), piece("Iğdır", 300, 1), piece("Ömer", 0, 2), piece("555 12", 150, 2)]
        #expect(TextLayout.arrange(pieces) == "Ad\tTelefon\tŞehir\nIşıl\t\tIğdır\nÖmer\t555 12")
    }

    @Test func columnsOfProseAreReadOneAfterTheOther() {
        let left = ["Sabah erkenden yola çıktık ve", "deniz kıyısında bir süre", "durup kahvaltı ettik. Hava", "serindi ama güneş vardı."]
        let right = ["Öğleden sonra köye vardık,", "çay bahçesinde oturduk ve", "akşama kadar sohbet edip", "eski günleri konuştuk."]
        let pieces = left.enumerated().map { piece($1, 0, $0 + 2) } + right.enumerated().map { piece($1, 300, $0 + 2) } + [piece("Bir Günün Hikâyesi, uzun bir başlık olarak iki sütunu da örter", 0, 0)]
        #expect(TextLayout.arrange(pieces.shuffled()) == "Bir Günün Hikâyesi, uzun bir başlık olarak iki sütunu da örter\n\n" + left.joined(separator: "\n") + "\n\n" + right.joined(separator: "\n"))
    }

    @Test func numbersInColumnsAreATableEvenWhenEven() {
        let pieces = (0..<4).flatMap { row in (0..<3).map { piece("1\(row)\($0),50", CGFloat($0) * 150, row) } }
        #expect(TextLayout.arrange(pieces).split(separator: "\n").allSatisfy { $0.split(separator: "\t").count == 3 })
    }

    @Test func codeKeepsItsIndentation() {
        let pieces = [piece("func selam() {", 0, 0), piece("if acik {", 32, 1), piece("yazdir()", 64, 2), piece("return 1", 32, 3)]
        #expect(TextLayout.arrange(pieces) == "func selam() {\n    if acik {\n        yazdir()\n    return 1")
    }

    @Test func ordinaryTextIsNotIndented() {
        let pieces = [piece("Ortalanmış başlık", 40, 0, letter: 9), piece("biraz daha uzun bir satır", 0, 1, letter: 7), piece("son satır burada", 30, 2, letter: 8)]
        #expect(TextLayout.arrange(pieces) == "Ortalanmış başlık\nbiraz daha uzun bir satır\nson satır burada")
    }

    /// In an ordinary font, where the letters of each line come out a little wider or narrower.
    private func at(_ text: String, _ x: CGFloat, _ y: CGFloat) -> TextLayout.Piece {
        .init(text, CGRect(x: x, y: y, width: CGFloat(text.count) * (7.2 + CGFloat(text.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5) * 0.4), height: 16))
    }

    /// Two columns whose lines don't stand level, as a page beside a sidebar: every line was a row of its own, and the two
    /// texts came out line by line in turn.
    @Test(arguments: [0, 5, 8, 9, 11, 13, 14, 17] as [CGFloat], [22, 28] as [CGFloat])
    func columnsNeedNotStandLevel(shift: CGFloat, pitch: CGFloat) {
        let left = ["Sabah erkenden yola çıktık ve", "deniz kıyısında bir süre", "durup kahvaltı ettik. Hava", "serindi ama güneş vardı."]
        let right = ["Öğleden sonra köye vardık,", "çay bahçesinde oturduk ve", "akşama kadar sohbet edip", "eski günleri konuştuk."]
        let pieces = left.enumerated().map { at($1, 0, CGFloat($0) * pitch) } + right.enumerated().map { at($1, 300, CGFloat($0) * pitch + shift) }
        #expect(TextLayout.arrange(pieces.shuffled()) == left.joined(separator: "\n") + "\n\n" + right.joined(separator: "\n"))
    }

    /// One goes on above and below the other, has a paragraph's empty line in it, and a heading stands over both.
    @Test func columnsNeedNotBeEquallyLong() {
        let left = (1...8).map { "Uzun sütunun \($0). satırı burada" }, right = (1...4).map { "Kenardaki notun \($0). satırı" }, heading = "Bir Günün Hikâyesi, uzun bir başlık olarak iki sütunu da örter"
        let pieces = left.enumerated().map { at($1, 0, 60 + CGFloat($0) * 22 + ($0 > 4 ? 12 : 0)) } + right.enumerated().map { at($1, 320, 114 + CGFloat($0) * 22) } + [at(heading, 0, 0)]
        #expect(TextLayout.arrange(pieces.shuffled()) == heading + "\n\n" + left[..<5].joined(separator: "\n") + "\n\n" + left[5...].joined(separator: "\n") + "\n\n" + right.joined(separator: "\n"))
    }

    /// A setting with a line under it and its value between the two is not two texts, and neither are the sides of a chat.
    @Test func settingsAndChatsKeepTheirOrder() {
        let settings = (0..<4).flatMap { [at("Ayarın uzunca adı burada \($0)", 0, CGFloat($0) * 60), at("altında açıklaması da var \($0)", 0, CGFloat($0) * 60 + 20), at("Şu anda açık durumda \($0)", 400, CGFloat($0) * 60 + 10)] }
        #expect(TextLayout.arrange(settings).split(separator: "\n").prefix(3) == ["Ayarın uzunca adı burada 0", "Şu anda açık durumda 0", "altında açıklaması da var 0"])
        let chat = (0..<8).map { at("Mesajın \($0). satırı da böyle", $0 % 2 == 0 ? 0 : 300, CGFloat($0) * 30) }
        #expect(TextLayout.arrange(chat).split(separator: "\n").map(String.init) == chat.map(\.text))
    }

    @Test func codeKeepsItsIndentationBesideAComment() {
        let pieces = [piece("func selam() {", 0, 0), piece("let ad = oku()", 32, 1), piece("// bir", 220, 1), piece("yazdir(ad)", 32, 2), piece("}", 0, 3)]
        #expect(TextLayout.arrange(pieces) == "func selam() {\n    let ad = oku()\t// bir\n    yazdir(ad)\n}")
        // The page's edge counts, not that of the lines before the comment.
        let inner = [piece("ilkSatir()", 32, 0), piece("ikinci(ad)", 32, 1), piece("ucuncu(ad)", 32, 2), piece("// not", 220, 2), piece("}", 0, 3)]
        #expect(TextLayout.arrange(inner) == "    ilkSatir()\n    ikinci(ad)\n    ucuncu(ad)\t// not\n}")
    }

    @Test func codeKeepsItsIndentationBesideLineNumbers() {
        let code = [("func selam() {", 0), ("if acik {", 4), ("yazdir(ad)", 8), ("return ad()", 4), ("}", 0)]
        let pieces = code.enumerated().flatMap { [piece("\($0 + 1)", 0, $0), piece($1.0, 48 + CGFloat($1.1) * 8, $0)] }
        #expect(TextLayout.arrange(pieces) == "1\tfunc selam() {\n2\t    if acik {\n3\t        yazdir(ad)\n4\t    return ad()\n5\t}")
    }

    @Test func nothingIsNothing() {
        #expect(TextLayout.arrange([]) == "" && TextLayout.arrange([piece("  ", 0, 0)]) == "")
        #expect(TextLayout.lineCount("a\n\nb\n  \nc") == 3 && TextLayout.lineCount("") == 0)
    }
}

@Suite struct TurkishTextTests {
    @Test(arguments: [
        ("Istanbul'a giden", "İstanbul'a giden"), ("istanbul", "İstanbul"), ("Izmir ve Ileri", "İzmir ve İleri"), ("Iptal Et", "İptal Et"),
        ("GIRİŞ ÜCRETSİZ", "GİRİŞ ÜCRETSİZ"), ("GiRiŞ", "GİRİŞ"), ("TESLIM", "TESLİM"), ("ISTANBUL", "İSTANBUL"), ("SIPARIŞ", "SİPARİŞ"), ("Işaretli", "İşaretli"),
        ("GIRIŞ", "GİRİŞ"), ("GIRIŞI", "GİRİŞİ"), ("IHTIYACI", "İHTİYACI"), ("INSANLARI", "İNSANLARI"), ("IPTALI", "İPTALİ"), ("KIRŞEHIR", "KIRŞEHİR"), ("KIYMETLI", "KIYMETLİ"),
        ("Internet şifresi", "İnternet şifresi"), ("  Izmir  ", "  İzmir  "),
    ])
    func lostDotsComeBack(read: String, meant: String) { #expect(TurkishText.repair(read) == meant) }

    @Test(arguments: ["Iğdır'da ılık", "Işık", "Isparta", "Irmak", "Ilık", "Islak", "ÇIKIŞ", "KIRMIZI", "SAĞDAN", "KİRALIK", "ALIŞVERİŞ", "iyi günler", "için", "Kesit", "iPhone", "I", "İzmir", "YIL",
                      "İHTİYACI", "İNSANLARI", "İLANLARI", "İMZALI", "İNANILMAZ", "KIRŞEHİR", "KIYMETLİ", "KISMEN", "KIDEM", "TIBBİ", "İTHALATI", "İNŞAATI",
                      "iOS için yeni sürüm çıktı", "WiFi şifresi", "16 GiB kullanılıyor", "LiDAR ışını", "GİB",
                      "Başvuru: www.istanbul.gov.tr", "Şikâyet: info@izmir.bel.tr", "ışık istanbul.pdf", "https://example.com/tr/izmir ışığı",
                      "IMEI numarası", "Intel işlemci", "EDIT düğmesine bas", "INSERT INTO sehir VALUES ('Iğdır')", "NETFLIX aboneliği"])
    func rightWordsStay(word: String) { #expect(TurkishText.repair(word) == word) }

    @Test func otherLanguagesAreRecognizedByTheirLetters() {
        #expect(TurkishText.looksTurkish("Çalışma saatleri") && !TurkishText.looksTurkish("Ihre Größe") && !TurkishText.looksTurkish("In the end"))
        #expect(TurkishText.withoutLookalikes("șoför Șişli") == "şoför Şişli")
    }
}
