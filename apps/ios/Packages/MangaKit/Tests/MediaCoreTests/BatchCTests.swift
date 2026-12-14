import Foundation
import Testing
@testable import MediaCore

/// Search split by type, the download chooser's filter, Continue watching hides, loaded subtitle files and SubtitleCat
/// (synthetic HTML modelled on the site's search and release pages).
struct UnifiedSearchTests {
    private struct Hit: Equatable {
        let kind: String
        let title: String
    }

    private func key(_ hit: Hit) -> String {
        "\(hit.kind)|\(hit.title)"
    }

    @Test func sectionsAreOrderedAndEmptyOnesDropped() {
        let rows = UnifiedSearch.group([
            .manga: [Hit(kind: "manga", title: "Dune")],
            .movies: [Hit(kind: "movie", title: "Dune"), Hit(kind: "movie", title: "Dune Part Two")],
            .library: [Hit(kind: "movie", title: "Dune")],
            .shows: [],
        ], key: key)
        #expect(rows.map(\.section) == [.library, .movies, .manga])
        // The movie already in the library isn't repeated under Movies; the manga of the same name stays.
        #expect(rows[1].items == [Hit(kind: "movie", title: "Dune Part Two")])
        #expect(rows[2].items.count == 1)
    }

    @Test func duplicatesAcrossCatalogsCollapse() {
        let rows = UnifiedSearch.group([
            .shows: [Hit(kind: "tv", title: "Shōgun"), Hit(kind: "tv", title: "shogun!"), Hit(kind: "tv", title: "X")],
        ], key: key)
        #expect(rows.first?.items.map(\.title) == ["Shōgun", "X"])
    }

    @Test func previewAndSeeAll() {
        let hits = (1 ... 15).map { Hit(kind: "anime", title: "Title \($0)") }
        let row = UnifiedSearch.group([.anime: hits], key: key, previewLimit: 12)[0]
        #expect(row.preview.count == 12)
        #expect(row.hasMore)
        #expect(UnifiedSearch.group([.anime: Array(hits.prefix(3))], key: key)[0].hasMore == false)
    }

    @Test func catalogTypes() {
        #expect(UnifiedSearch.section(forCatalogType: "movie") == .movies)
        #expect(UnifiedSearch.section(forCatalogType: "series") == .shows)
        #expect(UnifiedSearch.section(forCatalogType: "anime") == .anime)
        #expect(UnifiedSearch.section(forCatalogType: "other") == nil)
        #expect(UnifiedSearch.Section.allCases.map(\.title) == [
            "In your library",
            "Movies",
            "TV shows",
            "Anime",
            "Manga",
            "Books",
        ])
    }

    @Test func libraryMatching() {
        #expect(UnifiedSearch.libraryMatches(title: "Frieren: Beyond Journey's End", query: "frieren journey"))
        #expect(UnifiedSearch.libraryMatches(title: "Pokémon", query: "pokemon"))
        #expect(!UnifiedSearch.libraryMatches(title: "Bleach", query: "naruto"))
        #expect(!UnifiedSearch.libraryMatches(title: "Bleach", query: "  "))
    }
}

struct DownloadSourcesTests {
    private let web = MediaStream(url: "https://cdn.example/movie.mp4", label: "Add-on A")
    private let hls = MediaStream(url: "https://cdn.example/master.m3u8", label: "Add-on B")
    private let mkv = MediaStream(url: "https://cdn.example/movie.mkv", label: "Add-on C")
    private let magnet = MediaStream(url: "magnet:?xt=urn:btih:abc", label: "Seeder")
    private let p2p = MediaStream(url: "yorin-torrent://abc:-", label: "Seeder · P2P")
    private let torbox = MediaStream(url: "yorin-torbox://abc:1", label: "TorBox · Seeder", container: .mp4)
    private let realdebrid = MediaStream(url: "yorin-realdebrid://abc:1", label: "Real-Debrid · Seeder", container: .mp4)

    @Test func torrentsAndMKVAreNeverOffered() {
        #expect(DownloadSources.isDownloadable(web))
        #expect(DownloadSources.isDownloadable(hls))
        #expect(DownloadSources.isDownloadable(torbox))
        #expect(DownloadSources.isDownloadable(realdebrid))
        #expect(!DownloadSources.isDownloadable(mkv))
        #expect(!DownloadSources.isDownloadable(magnet))
        #expect(!DownloadSources.isDownloadable(p2p))
        #expect(DownloadSources.preferring(nil, [p2p, web, mkv, torbox, realdebrid]) == [web, torbox, realdebrid])
    }

    @Test func rememberedSourceComesFirst() {
        #expect(DownloadSources.preferring("Add-on B", [web, hls]) == [hls, web])
        // A TorBox pick and the add-on's own web streams count as one source.
        let addonWeb = MediaStream(url: "https://x/y.mp4", label: "Seeder")
        #expect(DownloadSources.preferring("TorBox · Seeder", [web, addonWeb, torbox]) == [addonWeb, torbox, web])
        // A Real-Debrid pick and the add-on's own web streams count as one source.
        #expect(DownloadSources.preferring("Real-Debrid · Seeder", [web, addonWeb, realdebrid])
            == [addonWeb, realdebrid, web])
        #expect(DownloadSources.preferring("Gone", [web, hls]) == [web, hls])
    }

    @Test func explainsWhyNothingDownloads() {
        #expect(DownloadSources.unavailable([web]) == nil)
        #expect(DownloadSources.unavailable([]) == .noStreams)
        #expect(DownloadSources.unavailable([], torrents: 3) == .onlyTorrents(3))
        #expect(DownloadSources.unavailable([p2p, magnet]) == .onlyTorrents(2))
        #expect(DownloadSources.unavailable([mkv, p2p]) == .unsupported(1))
        #expect(DownloadSources.Unavailable.onlyTorrents(2).message.contains("can't be downloaded"))
    }
}

struct ContinueWatchingHidesTests {
    private struct Item: Equatable {
        let id: Int64
        let last: Int64
    }

    @Test func hiddenUntilWatchedAgain() {
        var hides = ContinueWatchingHides()
        let items = [Item(id: 1, last: 100), Item(id: 2, last: 200), Item(id: 3, last: 300)]
        hides.hide(2, at: 250)
        #expect(hides.visible(items, mediaID: \.id, lastWatched: \.last).map(\.id) == [1, 3])
        // Watched after hiding: back.
        let later = [Item(id: 1, last: 100), Item(id: 2, last: 400)]
        #expect(hides.visible(later, mediaID: \.id, lastWatched: \.last).map(\.id) == [1, 2])
        hides.prune(lastWatched: [2: 400])
        #expect(hides.hiddenAt.isEmpty)
    }

    @Test func undoAndPersistence() throws {
        var hides = ContinueWatchingHides()
        hides.hide(7, at: 10)
        hides.unhide(7)
        #expect(!hides.isHidden(7, lastWatched: 5))
        hides.hide(8, at: 10)
        let data = try JSONEncoder().encode(hides)
        #expect(try JSONDecoder().decode(ContinueWatchingHides.self, from: data) == hides)
    }

    @Test func keepsTheNewestWhenFull() {
        var hides = ContinueWatchingHides()
        for id in 0 ... Int64(ContinueWatchingHides.limit) {
            hides.hide(id, at: id)
        }
        #expect(hides.hiddenAt.count == ContinueWatchingHides.limit)
        #expect(hides.hiddenAt[0] == nil)
    }
}

struct SubtitleFilesTests {
    @Test func acceptedFilesAndLabels() {
        #expect(SubtitleFiles.isSupported("Movie.EN.SRT"))
        #expect(SubtitleFiles.isSupported("a.ass") && SubtitleFiles.isSupported("a.ssa"))
        #expect(SubtitleFiles.isSupported("a.vtt") && SubtitleFiles.isSupported("a.sub"))
        #expect(SubtitleFiles.isSupported("subs.zip"))
        #expect(!SubtitleFiles.isSupported("movie.mp4"))
        #expect(SubtitleFiles.label(fileName: "Movie.srt") == "Custom · Movie.srt")
        #expect(SubtitleFiles.isCustom(label: "Custom · Movie.srt"))
        #expect(SubtitleFiles.format(fileName: "x.ssa") == "ass")
        #expect(SubtitleFiles.format(fileName: "x.sub") == "srt")
        #expect(SubtitleFiles.language(fileName: "Movie.2010.en.srt") == "en")
        #expect(SubtitleFiles.language(fileName: "Show_S01E02_ger.ass") == "ger")
        #expect(SubtitleFiles.language(fileName: "Movie.2010.srt") == nil)
    }

    @Test func zipEntry() {
        #expect(SubtitleFiles.entryInZip(["__MACOSX/._a.srt", "folder/", "readme.txt", "b.ass", "a.srt"]) == "a.srt")
        #expect(SubtitleFiles.entryInZip(["x.vtt", "y.ass"]) == "y.ass")
        #expect(SubtitleFiles.entryInZip(["readme.txt"]) == nil)
    }

    @Test func microDVD() {
        let text = "{1}{1}25\n{25}{75}Hello|{y:i}world\n{100}{150}/Italic line\n"
        #expect(SubtitleFiles.isMicroDVD(text))
        #expect(!SubtitleFiles.isMicroDVD("1\n00:00:01,000 --> 00:00:02,000\nHi\n"))
        let document = SubtitleParser.parse(text: text)
        #expect(document.cues.count == 2)
        #expect(document.cues[0].startMs == 1000)
        #expect(document.cues[0].endMs == 3000)
        #expect(document.cues[0].text == "Hello\nworld")
        #expect(document.cues[1].text == "Italic line")
    }

    @Test func languagesAndFlags() {
        #expect(SubtitleLanguages.defaults(preferred: ["et-EE", "en-GB"]) == ["et", "en"])
        #expect(SubtitleLanguages.defaults(preferred: ["pt-BR"]) == ["pt-br", "en"])
        #expect(SubtitleLanguages.defaults(preferred: []) == ["en"])
        let refs = [
            SubtitleRef(url: "1", label: "English", lang: "eng"),
            SubtitleRef(url: "2", label: "French", lang: "fr"),
            SubtitleRef(url: "3", label: "Unknown"),
        ]
        #expect(SubtitleLanguages.filter(refs, languages: ["en"], showAll: false).map(\.url) == ["1", "3"])
        #expect(SubtitleLanguages.filter(refs, languages: ["en"], showAll: true).count == 3)
        #expect(SubtitleLanguages.filter(refs, languages: [], showAll: false).count == 3)
        #expect(SubtitleLanguages.flag("en") == "🇬🇧")
        #expect(SubtitleLanguages.flag("pt-BR") == "🇧🇷")
        #expect(SubtitleLanguages.flag("ger") == "🇩🇪")
        #expect(SubtitleLanguages.flag("xx") == nil)
        #expect(SubtitleLanguages.flag(nil) == nil)
    }
}

struct SubtitleCatTests {
    static let searchHTML = """
    <table class="table sub-table"><thead><tr><th colspan="2"><h2>2 subtitles found</h2></th></tr></thead>
    <tbody>
    \t<tr>
    \t\t<td><a href="subs/1655/Inception.2010.1080p.BrRip.x264.html">Inception.2010.1080p.BrRip.x264</a> (translated from English)</td>
    \t\t<td class="sub-table__stars"><span title="Rated good by users">👍</span></td>
    \t\t<td class="sub-table__metric"><span class="sub-table__metric-label">Size</span><span class="sub-table__metric-value">132 KB</span></td>
    \t\t<td class="sub-table__metric"><span class="sub-table__metric-label">Downloads</span><span class="sub-table__metric-value">22<span class="sub-table__metric-unit"> downloads</span></span></td>
    \t\t<td class="sub-table__metric"><span class="sub-table__metric-label">Languages</span><span class="sub-table__metric-value">5<span class="sub-table__metric-unit"> languages</span></span></td>
    \t</tr>
    \t<tr>
    \t\t<td><a href="subs/1821/Inception%20%282010%29.html">Inception (2010) &amp; more</a> (translated from Croatian)</td>
    \t\t<td class="sub-table__stars">&nbsp;</td>
    \t\t<td class="sub-table__metric"><span class="sub-table__metric-value">115 KB</span></td>
    \t</tr>
    </tbody></table>
    """

    static let releaseHTML = """
    <div class="col-md-6 col-lg-4">
      <div class="sub-single">
        <span><img src="/assets/flags/za.png" alt="af" class="flag"></span>
        <span>Afrikaans</span>
    <span><button id="af" onclick="translate_from_server_folder('af', 'X-orig.srt', '/subs/1655/')" class="yellow-link">Translate</button></span>
      </div>
      <!-- ./Sub single -->
    </div><div class="col-md-6 col-lg-4">
      <div class="sub-single">
        <span><img src="/assets/flags/ae.png" alt="ar" class="flag"></span>
        <span>Arabic</span>
    <span><a id="download_ar" onclick="log_download(1);" href="/subs/1658/X-ar.srt" class="green-link">Download</a></span>
      </div>
      <!-- ./Sub single -->
    </div><div class="col-md-6 col-lg-4">
      <div class="sub-single">
        <span><img src="/assets/flags/gb.png" alt="en" class="flag"></span>
        <span>English</span>
    <span><a id="download_en" href="/subs/1655/X-en.srt" class="green-link">Download</a></span>
      </div>
      <!-- ./Sub single -->
    </div>
    <footer><a href="/subs/9/other.srt">not a language</a></footer>
    """

    @Test func queriesAndURLs() {
        #expect(SubtitleCat.query(title: " Breaking Bad ", season: 1, episode: 5) == "Breaking Bad S01E05")
        #expect(SubtitleCat.query(title: "Inception", season: nil, episode: nil) == "Inception")
        #expect(SubtitleCat
            .searchURL("Tom & Jerry") == "https://www.subtitlecat.com/index.php?search=Tom%20%26%20Jerry")
    }

    @Test func parsesSearchResults() {
        let releases = SubtitleCat.parseSearch(Self.searchHTML)
        #expect(releases.count == 2)
        #expect(releases[0].title == "Inception.2010.1080p.BrRip.x264")
        #expect(releases[0].pageURL == "https://www.subtitlecat.com/subs/1655/Inception.2010.1080p.BrRip.x264.html")
        #expect(releases[0].originalLanguage == "English")
        #expect(releases[0].size == "132 KB")
        #expect(releases[0].downloads == 22)
        #expect(releases[0].languageCount == 5)
        #expect(releases[1].title == "Inception (2010) & more")
        #expect(releases[1].downloads == nil)
        #expect(SubtitleCat.parseSearch("<html>no results</html>").isEmpty)
    }

    @Test func parsesReleaseLanguagesSkippingTranslations() {
        let downloads = SubtitleCat.parseRelease(Self.releaseHTML)
        #expect(downloads.map(\.code) == ["ar", "en"])
        #expect(downloads[0].name == "Arabic")
        #expect(downloads[0].url == "https://www.subtitlecat.com/subs/1658/X-ar.srt")
        let release = SubtitleCat.Release(title: "X", pageURL: "p")
        let ref = SubtitleCat.ref(downloads[1], release: release)
        #expect(ref.label == "English · SubtitleCat")
        #expect(ref.lang == "en")
        #expect(ref.format == "srt")
    }

    @Test func clientCachesAndSendsUserAgent() async throws {
        let http = CatStubHTTP(pages: [
            SubtitleCat.searchURL("Inception"): Self.searchHTML,
            "https://www.subtitlecat.com/subs/1655/Inception.2010.1080p.BrRip.x264.html": Self.releaseHTML,
        ])
        let client = SubtitleCatClient(http: http, userAgent: "Yorin/1.0 (+https://yorin.app)")
        let first = try await client.search("Inception")
        let again = try await client.search("inception")
        #expect(first == again)
        let langs = try await client.downloads(first[0])
        _ = try await client.downloads(first[0])
        #expect(langs.count == 2)
        let log = await http.log
        #expect(log.count == 2)
        #expect(log.allSatisfy { $0.agent == "Yorin/1.0 (+https://yorin.app)" })
    }

    @Test func clientReportsErrors() async {
        let client = SubtitleCatClient(http: CatStubHTTP(pages: [:]), userAgent: "Yorin")
        await #expect(throws: SubtitleCatError.status(404)) { try await client.search("x") }
    }
}

private actor CatStubHTTP: MediaHTTP {
    let pages: [String: String]
    var log: [(url: String, agent: String?)] = []

    init(pages: [String: String]) {
        self.pages = pages
    }

    func get(_ url: String, headers: [String: String]) async throws -> MediaHTTPResponse {
        log.append((url, headers["User-Agent"]))
        guard let page = pages[url] else { return MediaHTTPResponse(status: 404, body: Data()) }
        return MediaHTTPResponse(status: 200, body: Data(page.utf8))
    }
}
