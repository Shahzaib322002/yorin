import Testing
@testable import MangaCore

/// Cases from the comments in J2K's ChapterRecognition.kt and Tachiyomi's former
/// ChapterRecognitionTest, which this is a port of.
struct ChapterRecognitionTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let manga: String
        let name: String
        let expected: Float

        var testDescription: String {
            "\(name) → \(expected)"
        }
    }

    static let cases: [Case] = [
        Case(manga: "Mokushiroku Alice", name: "Mokushiroku Alice Vol.1 Ch. 4: Misrepresentation", expected: 4),
        Case(manga: "Bleach", name: "Bleach 567: Down With Snowwhite", expected: 567),
        Case(manga: "Solanin", name: "Solanin 028 Vol. 2", expected: 28),
        Case(manga: "Prison School", name: "Prison School 12 v.1 vol004 version1243 volume64", expected: 12),
        Case(manga: "One Piece", name: "One Piece 12 special", expected: 12.97),
        Case(manga: "Ayame", name: "Vol.1 Ch.4.1: Extra", expected: 4.1),
        Case(manga: "Ayame", name: "Ch.4a: Part A", expected: 4.1),
        Case(manga: "Ayame", name: "Ch.4.b: Part B", expected: 4.2),
        Case(manga: "Ayame", name: "Ch.4 extra", expected: 4.99),
        Case(manga: "Ayame", name: "Ch.4 omake", expected: 4.98),
        Case(manga: "Kuro", name: "Chapter 13", expected: 13),
        Case(manga: "Kuro", name: "Chapter 13-5", expected: 13.5),
        Case(manga: "Kuro", name: "Ch.036", expected: 36),
        Case(manga: "Kuro", name: "Oneshot", expected: -1),
    ]

    @Test(arguments: cases)
    func recognises(_ testCase: Case) {
        let number = ChapterRecognition.parseChapterNumber(name: testCase.name, mangaTitle: testCase.manga)
        #expect(abs(number - testCase.expected) < 0.0001)
    }

    @Test func keepsANumberTheSourceGave() {
        #expect(ChapterRecognition.parseChapterNumber(name: "Ch.5", mangaTitle: "", current: 7) == 7)
        #expect(ChapterRecognition.parseChapterNumber(name: "Ch.5", mangaTitle: "", current: -2) == -2)
    }

    @Test func sanitizerDropsTheTitleAndSeparators() {
        #expect(ChapterSanitizer.sanitize("  One Piece - Chapter 1 ", mangaTitle: "One Piece") == "Chapter 1")
        #expect(ChapterSanitizer.sanitize("Chapter 2:", mangaTitle: "Other") == "Chapter 2")
    }
}
