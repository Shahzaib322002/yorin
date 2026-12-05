@testable import MediaCore
import Testing

/// The player's subtitle list filtered by the subtitle languages (`docs/subtitle-languages.md`).
struct SubtitleLanguagesTests {
    private let english = SubtitleRef(url: "e1", label: "English", lang: "eng")
    private let japanese = SubtitleRef(url: "e2", label: "日本語", lang: "jpn")
    private let spanish = SubtitleRef(url: "e3", label: "Español", lang: "spa")
    private let untagged = SubtitleRef(url: "e4", label: "Track 4", lang: nil)

    private var all: [SubtitleRef] {
        [english, japanese, spanish, untagged]
    }

    @Test func chosenListHidesOtherLanguagesButKeepsSelectedAndUnknown() {
        let shown = SubtitleLanguages.shown(all, languages: ["en"], chosen: true, showAll: false, selected: spanish)
        #expect(shown.known == [english, spanish])
        #expect(shown.other == [untagged])
        #expect(shown.hidden == 1)
    }

    @Test func showAllRevealsEverything() {
        let shown = SubtitleLanguages.shown(all, languages: ["en"], chosen: true, showAll: true, selected: nil)
        #expect(shown.known == [english, japanese, spanish])
        #expect(shown.other == [untagged])
        #expect(shown.hidden == 0)
    }

    @Test func untouchedDefaultFiltersNothing() {
        let shown = SubtitleLanguages.shown(all, languages: ["en"], chosen: false, showAll: false, selected: nil)
        #expect(shown.all.count == 4)
        #expect(shown.hidden == 0)
    }

    @Test func emptyListFiltersNothing() {
        let shown = SubtitleLanguages.shown(all, languages: [], chosen: true, showAll: false, selected: nil)
        #expect(shown.hidden == 0)
    }

    @Test func languageCodesMatch() {
        let refs = [
            SubtitleRef(url: "a", label: "x", lang: "en-US"),
            SubtitleRef(url: "b", label: "x", lang: "English"),
            SubtitleRef(url: "c", label: "English", lang: nil),
            SubtitleRef(url: "d", label: "x", lang: "pt-BR"),
            SubtitleRef(url: "e", label: "x", lang: "und"),
        ]
        let shown = SubtitleLanguages.shown(refs, languages: ["en", "pt-br"], chosen: true, showAll: false,
                                            selected: nil)
        #expect(shown.known.map(\.url) == ["a", "b", "c", "d"])
        #expect(shown.other.map(\.url) == ["e"])
        #expect(shown.hidden == 0)
    }

    @Test func knownLanguages() {
        #expect(MediaLanguage.isKnown("eng"))
        #expect(MediaLanguage.isKnown("English"))
        #expect(MediaLanguage.isKnown("pt_BR"))
        #expect(!MediaLanguage.isKnown("und"))
        #expect(!MediaLanguage.isKnown(""))
        #expect(!MediaLanguage.isKnown(nil))
        #expect(MediaLanguage.pickerCodes.contains("es-419"))
        #expect(MediaLanguage.pickerCodes.contains("pt-br"))
        #expect(MediaLanguage.pickerCodes.contains("en"))
    }
}
