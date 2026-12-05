import Foundation
import MangaCore
import Testing
@testable import AixRuntime
import SourceRuntime

/// Package, source list, filter, setting and defaults formats, without running any WebAssembly.
struct AixFormatTests {
    @Test func readsAPackage() throws {
        let package = try AixPackage(data: AixRuntimeTests.fixture("en.testsource-v3.aix"))
        #expect(package.info.id == "en.testsource")
        #expect(package.info.version == 3)
        #expect(package.info.urls?.count == 2)
        #expect(package.config.allowsBaseUrlSelect == true)
        #expect(package.listings.map(\.id) == ["latest", "popular"])
        #expect(package.wasm.starts(with: [0x00, 0x61, 0x73, 0x6D]))
        #expect(package.icon?.isEmpty == false)
        // A sort filter without an ID takes its title.
        #expect(package.filters.first?.id == "Sort")
    }

    @Test func rejectsANonZip() {
        #expect(throws: ZipArchive.Failure.self) { try AixPackage(data: Data("nope".utf8)) }
    }

    @Test func parsesASourceList() throws {
        let json = """
        {"name": "Community", "sources": [
          {"id": "multi.mangadex", "name": "MangaDex", "version": 14,
           "iconURL": "icons/multi.mangadex-v14.png", "downloadURL": "sources/multi.mangadex-v14.aix",
           "languages": ["en", "ja"], "contentRating": 1, "baseURL": "https://mangadex.org",
           "minAppVersion": "0.7.1"},
          {"id": "en.nsfw", "name": "Adult", "version": 2, "iconURL": "icons/a.png",
           "downloadURL": "sources/a.aix", "languages": ["en"], "contentRating": 2}
        ]}
        """
        let url = try #require(URL(string: "https://example.org/sources/index.min.json"))
        let list = try AixSourceList(data: Data(json.utf8), url: url)
        #expect(list.name == "Community")
        #expect(list.sources.count == 2)
        let dex = list.sources[0]
        #expect(dex.lang == "all")
        #expect(dex.containsNSFW && !dex.isNSFW)
        #expect(dex.packageURL(in: url)?.absoluteString
            == "https://example.org/sources/sources/multi.mangadex-v14.aix")
        #expect(dex.iconURL(in: url)?.absoluteString == "https://example.org/sources/icons/multi.mangadex-v14.png")
        #expect(list.sources[1].lang == "en")
        #expect(list.sources[1].isNSFW)
        #expect(AixSourceList.isAidokuList(Data(json.utf8)))
    }

    @Test func recognisesOtherIndexes() throws {
        let url = try #require(URL(string: "https://example.org/index.json"))
        let legacy = #"[{"id": "en.x", "lang": "en", "name": "X", "file": "x.aix", "version": 1, "nsfw": 0}]"#
        #expect(throws: AixSourceList.Failure.legacyFormat) { try AixSourceList(data: Data(legacy.utf8), url: url) }
        let javaScript = #"[{"pkg": "en.x", "file": "x.js", "name": "X"}]"#
        #expect(!AixSourceList.isAidokuList(Data(javaScript.utf8)))
        #expect(throws: AixSourceList.Failure.notASourceList) {
            try AixSourceList(data: Data(javaScript.utf8), url: url)
        }
    }

    @Test func mapsFiltersBothWays() throws {
        let json = """
        [{"type": "select", "id": "status", "title": "Status", "options": ["All", "Ongoing"],
          "ids": ["", "ongoing"]},
         {"type": "multi-select", "id": "genre", "title": "Genres", "canExclude": true,
          "options": ["Action", "Drama"], "ids": ["1", "2"]},
         {"type": "check", "id": "official", "title": "Official", "canExclude": true},
         {"type": "note", "text": "Hello"}]
        """
        let definitions = try JSONDecoder().decode([AixFilter].self, from: Data(json.utf8))
        var filters = definitions.map(\.appFilter)
        #expect(definitions.values(for: filters).isEmpty)
        filters[0] = .select(name: "Status", options: ["All", "Ongoing"], state: 1)
        filters[1] = .group(name: "Genres", filters: [
            .triState(name: "Action", state: .include),
            .triState(name: "Drama", state: .exclude),
        ])
        filters[2] = .triState(name: "Official", state: .exclude)
        #expect(definitions.values(for: filters) == [
            .select(id: "status", value: "ongoing"),
            .multiSelect(id: "genre", included: ["1"], excluded: ["2"]),
            .check(id: "official", value: 0),
        ])
    }

    @Test func mapsSettingsAndDefaults() throws {
        let json = """
        [{"type": "group", "title": "General", "items": [
          {"type": "switch", "key": "dataSaver", "title": "Data saver", "default": true},
          {"type": "segment", "key": "mode", "title": "Mode", "options": ["A", "B"], "default": 1},
          {"type": "multi-select", "key": "rating", "title": "Rating", "values": ["safe", "nsfw"],
           "default": ["safe"]},
          {"type": "login", "key": "login", "title": "Log in", "method": "oauth"}]}]
        """
        let settings = try AixSetting.decode(json: Data(json.utf8))
        #expect(settings.map(\.key) == ["dataSaver", "mode", "rating", "login"])
        #expect(settings.compactMap(\.preference).map(\.key) == ["dataSaver", "mode", "rating"])

        let suite = try #require(UserDefaults(suiteName: "aix-defaults-\(UUID().uuidString)"))
        let defaults = AixDefaults(
            defaults: suite,
            sourceID: 7,
            kinds: Dictionary(uniqueKeysWithValues: settings.compactMap(\.storedKind)),
            fallbacks: Dictionary(uniqueKeysWithValues: settings.compactMap(\.storedDefault))
        )
        #expect(defaults.get("dataSaver") == .bool(true))
        #expect(defaults.get("mode") == .int(1))
        // The settings form stores a segment's choice as a string; the source still reads an int.
        suite.set("0", forKey: "source_7_mode")
        #expect(defaults.get("mode") == .int(0))
        defaults.set("token", .string("abc"))
        #expect(defaults.get("token")?.encoded == PostcardWriter.encode { $0.string("abc") })
        #expect(defaults.get("rating") == .stringArray(["safe"]))
    }

    @Test func roundTripsMangaAndChapters() throws {
        var manga = AixManga(key: "/m/1", title: "Title")
        manga.authors = ["A", "B"]
        manga.tags = ["Action"]
        manga.status = .hiatus
        var chapter = AixChapter(key: "/c/1")
        chapter.chapterNumber = 10.5
        chapter.volumeNumber = 2
        chapter.title = "Start"
        chapter.dateUploaded = 1_700_000_000
        chapter.locked = true
        manga.chapters = [chapter]
        var reader = PostcardReader(PostcardWriter.encode { manga.encode(to: &$0) })
        let decoded = try AixManga(from: &reader)
        #expect(decoded == manga)
        #expect(decoded.sManga.author == "A, B")
        #expect(decoded.sManga.status == .onHiatus)
        let app = chapter.sChapter(mangaKey: "/m/1", multiLanguage: false)
        #expect(app.name == "(Locked) Vol. 2 Ch. 10.5 - Start")
        #expect(app.dateUpload == 1_700_000_000_000)
        #expect(AixChapterKey(app.url) == AixChapterKey(manga: "/m/1", chapter: "/c/1"))
    }
}

private extension AixSetting {
    var storedKind: (String, AixDefaults.Kind)? {
        valueKind.map { (key, $0) }
    }

    var storedDefault: (String, AixDefaults.Value)? {
        defaultValue.map { (key, $0) }
    }
}
