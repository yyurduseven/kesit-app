import Foundation
import NaturalLanguage

/// The languages text is read in: those this Mac is set to, in the person's own order, and always Turkish, German and
/// English besides, as far as macOS's recognizer knows them.
struct ReadingLanguages: Equatable, Sendable {
    static let always = ["tr-TR", "de-DE", "en-US"]

    /// As Vision calls them.
    let codes: [String]

    init(preferred: [String], supported: [String]) {
        var codes: [String] = []
        for code in preferred.compactMap({ Self.match($0, in: supported) }) + Self.always where !codes.contains(code) { codes.append(code) }
        self.codes = codes
    }

    /// "en-GB" is read as English, "zh-HK" with the traditional characters, "pt-PT" as the Portuguese there is.
    static func match(_ preferred: String, in supported: [String]) -> String? {
        let wanted = Locale.Language(identifier: Locale.Language(identifier: preferred).maximalIdentifier)
        let same = supported.filter { Locale.Language(identifier: $0).languageCode == wanted.languageCode }
        func fits(_ code: String) -> (script: Bool, region: Bool) {
            let language = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier)
            return (language.script == wanted.script, language.region == wanted.region)
        }
        return same.first { fits($0).script && fits($0).region } ?? same.first { fits($0).script } ?? same.first
    }

    private func has(_ language: String) -> Bool { codes.contains { $0.hasPrefix(language + "-") } }

    /// These scripts are read by a recognizer of their own, which macOS takes only when they come first or when it may look
    /// for itself. Measured: Japanese, Chinese and Korean after English went from nothing to everything, and Latin and
    /// Cyrillic letters lost nothing by it. Without such a language there is nothing to find out.
    var needsDetection: Bool { ["ja", "ko", "zh", "yue", "th", "ar", "ars"].contains(where: has) }

    /// Romanian has ș and ş where macOS sometimes gives one for Turkish; for its readers nothing may be "repaired".
    var isRomanian: Bool { has("ro") }

    /// What a text can be taken for.
    var constraints: [NLLanguage] { codes.map { NLLanguage(rawValue: $0.hasPrefix("zh-") ? $0 : String($0.prefix { $0 != "-" })) } }
}
