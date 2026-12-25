import Foundation

/// The language Kesit speaks: Turkish on a Mac set to Turkish, English on every other. macOS decides it from the languages
/// the app says it has (Info.plist) and the person's own order, or from the language they chose for Kesit alone in System
/// Settings → General → Language & Region → Applications. Both texts stand side by side wherever they are written, so
/// neither can be forgotten.
public enum Words {
    public static let isTurkish = speaksTurkish(Bundle.main.preferredLocalizations)

    static func speaksTurkish(_ localizations: [String]) -> Bool { localizations.first.map { $0 == "tr" || $0.hasPrefix("tr-") || $0.hasPrefix("tr_") } ?? false }

    public static func pick(_ english: String, _ turkish: String) -> String { isTurkish ? turkish : english }

    /// The same for what is shown, with the apostrophe macOS itself uses.
    public static func text(_ english: String, _ turkish: String) -> String { pick(english, turkish).replacingOccurrences(of: "'", with: "’") }

    /// How numbers and sizes are written: in Turkish as Turks write them, in English as the Mac's region does.
    public static let locale = isTurkish ? Locale(identifier: "tr_TR") : Locale.current

    /// "1.6" or "1,6".
    public static func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(locale)) }

    /// "60%", in Turkish "%60". `value` 1 is all of it.
    public static func percent(_ value: Double, tenths: Bool = false) -> String {
        let number = tenths ? decimal(value * 100) : "\(Int((value * 100).rounded()))"
        return pick(number + "%", "%" + number)
    }

    /// "one capture", "2 captures". Turkish has one form for both.
    public static func count(_ number: Int, _ one: String, _ many: String) -> String { number == 1 ? "1 \(one)" : "\(number) \(many)" }
}
