import Foundation

/// macOS reads Turkish well but often loses the dot of a capital İ ("Istanbul", "GIRİŞ") and sometimes gives the Romanian
/// ș for ş. Turkish vowel harmony tells most of these apart: after I come back vowels (Iğdır, Işık), after İ front ones
/// (İzmir, İleri). Words that break the rule are listed. What was read right must stay right: names, addresses, code.
public enum TurkishText {
    /// Repairs one line that is known to be Turkish.
    public static func repair(_ line: String) -> String {
        var result = ""
        for part in line.split(separator: " ", omittingEmptySubsequences: false) {
            let token = String(part)
            result += (result.isEmpty && part.startIndex == line.startIndex ? "" : " ") + (isAddress(token) ? token : words(of: token, afterNumber: result.last?.isNumber == true))
        }
        return result
    }

    /// "www.istanbul.gov.tr", "info@izmir.bel.tr", "istanbul.pdf": İstanbul would be another address.
    static func isAddress(_ token: String) -> Bool {
        if token.contains("@") || token.contains("://") || token.lowercased().hasPrefix("www.") { return true }
        let letters = Array(token)
        return letters.indices.dropFirst().dropLast().contains { letters[$0] == "." && (letters[$0 - 1].isLetter || letters[$0 - 1].isNumber) && letters[$0 + 1].isLowercase }
    }

    /// `afterNumber`: "16 GiB" is a size, GİB alone is the tax office.
    private static func words(of token: String, afterNumber: Bool) -> String {
        var result = "", word = "", number = afterNumber
        func done() {
            result += number && word.count == 3 && word.hasSuffix("iB") ? word : repairWord(word)
            number = false
        }
        for character in token {
            if character.isLetter {
                word.append(character)
                continue
            }
            if !word.isEmpty { done() }
            word = ""
            result.append(character)
            number = character.isNumber
        }
        if !word.isEmpty { done() }
        return result
    }

    /// Letters no other language read here has.
    public static func looksTurkish(_ line: String) -> Bool { line.contains { "ığşİĞŞ".contains($0) } }

    /// Safe in every language: neither letter exists in Turkish, German or English.
    public static func withoutLookalikes(_ line: String) -> String { String(line.map { $0 == "ș" ? "ş" : $0 == "Ș" ? "Ş" : $0 }) }

    static func repairWord(_ word: String) -> String {
        guard word.count > 1, word.contains(where: { "Iiİ".contains($0) }) else { return word }
        if foreign.contains(word) || word.contains(where: { "qwxQWX".contains($0) }) { return word }
        let letters = Array(word)
        let capitals = letters.filter { $0.isUppercase || $0 == "i" }.count
        // All capitals, though a dotted one may have been read as a small i ("GiRiŞ").
        if capitals == letters.count, letters.contains(where: { $0.isUppercase }), letters.count > 2 {
            let dotted = letters.map { $0 == "i" ? "İ" : $0 }
            let small = dotted.map(lower)
            if let stem = stem(of: small) {
                // The stem as the list spells it, then each I by the vowel before it. A dot that was read stays.
                var last = palatal.contains(stem) ? "i" : stem.last { "aâeıioöuü".contains($0) } ?? "a"
                var result = stem.map { $0 == "i" ? "İ" : $0 == "ı" ? "I" : Character($0.uppercased()) }
                for (letter, plain) in zip(dotted, small).dropFirst(stem.count) {
                    let isFront = letter == "I" && "eiöü".contains(last)
                    result.append(isFront ? "İ" : letter)
                    if "aâeıioöuü".contains(plain) { last = isFront ? "i" : plain }
                }
                return String(result)
            }
            // Only front vowels beside the unsure ones: every I is an İ. A word from the list is known by its letters.
            let sure = Set(small.filter { "aeoöuü".contains($0) }), mixed = dotted.contains("İ")
            let isFront = sure.isDisjoint(with: "aou") && (mixed || !sure.isDisjoint(with: "eöü"))
            return isFront ? String(dotted.map { $0 == "I" ? "İ" : $0 }) : String(dotted)
        }
        guard letters.dropFirst().allSatisfy(\.isLowercase) else { return word }
        let small = letters.map(lower)
        if letters[0] == "I" {
            let next = small.dropFirst().first { "aeıioöuü".contains($0) }
            if isListed(small) || next.map({ "eiöü".contains($0) }) == true { return "İ" + String(letters.dropFirst()) }
        } else if letters[0] == "i", places.contains(where: { String(small).hasPrefix($0) }) {
            return "İ" + String(letters.dropFirst())
        }
        return word
    }

    private static func lower(_ character: Character) -> Character {
        switch character {
        case "I": "ı"
        case "İ": "i"
        default: Character(character.lowercased())
        }
    }

    /// Without the difference between ı and i, which is what is unsure.
    private static func isListed(_ word: [Character]) -> Bool {
        let plain = String(word.map { $0 == "ı" ? "i" : $0 })
        return breakers.contains { plain.hasPrefix($0) }
    }

    private static func stem(of word: [Character]) -> String? {
        let plain = String(word.map { $0 == "ı" ? "i" : $0 })
        return (breakers + hard + soft).filter { plain.hasPrefix($0.replacingOccurrences(of: "ı", with: "i")) }.max { $0.count < $1.count }
    }

    /// An I before a front vowel.
    private static let hard = ["kırşehir", "kıymet", "kısme", "kıdem", "kıble", "tıbb", "sıhh"]
    /// Written with I throughout they would follow the rule as well, but there are no such words.
    private static let soft = ["giriş", "bilgi"]
    /// Their l is soft: iptali, ihmali.
    private static let palatal: Set = ["iptal", "ihlal", "ihmal", "ithal", "imal"]
    /// Seen in Turkish lines and not Turkish. Words with q, w or x need no list.
    private static let foreign: Set = ["iOS", "HiFi", "LiDAR", "IMEI", "Intel", "INTEL", "EDIT", "INSERT", "IDE", "SIEMENS", "Item", "ITEM", "Interface", "INTERFACE",
                                       "LINE", "TIME", "TITLE", "SERVICE", "DEVICE", "PRIME"]

    /// Always written with a capital.
    private static let places = ["istanbul", "izmir", "ingiltere", "italya", "ispanya", "isviçre", "isveç", "irlanda", "iskoçya", "iskenderun"]

    /// Starts of common words with an İ before a back vowel. Isparta is one of the few places with an I.
    private static let breakers = [
        "istanbul", "iptal", "ihale", "ihracat", "ithal", "ihtiyaç", "ihtiyac", "ihbar", "ihlal", "ihsan", "ilan", "ilaç", "ilac", "ilave", "ilham", "imal", "imar", "imza", "imkan", "imkân",
        "inan", "insan", "inşa", "ipucu", "irlanda", "irtibat", "ispanya", "ispat", "israf", "israil", "islam", "italya", "itfaiye", "ittifak", "itibar", "itina", "izah", "izan", "işaret",
        "iade", "iddia", "idrar", "ifa", "iflas", "iftar", "ihmal", "ikram", "ikaz", "iktidar", "iktisat", "inkar", "intikam", "iskonto", "iskambil", "istasyon", "istatistik", "istifa",
        "itiraz", "itiraf", "icat", "icra", "ibadet", "ibraz", "ibaret", "sipariş",
    ]
}
