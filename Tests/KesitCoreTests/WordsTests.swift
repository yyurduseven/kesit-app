import Testing
@testable import KesitWords

/// Which language Kesit speaks. The texts themselves stand in pairs where they are written, so the compiler sees to it that
/// none is missing.
@Suite struct WordsTests {
    @Test func turkishForTurksAndEnglishForEveryoneElse() {
        #expect(Words.speaksTurkish(["tr"]) && Words.speaksTurkish(["tr-TR", "en"]) && Words.speaksTurkish(["tr_TR"]))
        #expect(!Words.speaksTurkish(["en", "tr"]) && !Words.speaksTurkish(["de"]) && !Words.speaksTurkish([]) && !Words.speaksTurkish(["trv"]))
    }

    @Test func oneAndMany() {
        #expect(Words.count(1, "line", "lines") == "1 line" && Words.count(0, "line", "lines") == "0 lines" && Words.count(12, "line", "lines") == "12 lines")
    }
}
