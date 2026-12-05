import Foundation
import Testing
@testable import MediaCore

/// Library's "Your servers" strip, Source filter and poster badge.
struct LibraryServersTests {
    private let servers = [
        LibraryServer(sourceID: 10, kind: .jellyfin, name: "Living room"),
        LibraryServer(sourceID: 20, kind: .smb, name: "NAS"),
    ]
    private let en = Locale(identifier: "en_US")

    private struct Item {
        var id: Int
        var source: Int64
    }

    private let items = [
        Item(id: 1, source: 10), Item(id: 2, source: 3), Item(id: 3, source: 20), Item(id: 4, source: 10),
    ]

    @Test func statusText() {
        #expect(LibraryServerStatus.signedIn(movies: 1240, shows: 86).text(locale: en)
            == "Signed in · 1,240 movies · 86 shows")
        #expect(LibraryServerStatus.signedIn(movies: 1, shows: 1).text(locale: en) == "Signed in · 1 movie · 1 show")
        #expect(LibraryServerStatus.signedIn(movies: 0, shows: 12).text(locale: en) == "Signed in · 12 shows")
        #expect(LibraryServerStatus.signedIn(movies: nil, shows: nil).text(locale: en) == "Signed in")
        #expect(LibraryServerStatus.signedOut.text() == "Signed out — sign in again")
        #expect(LibraryServerStatus.unreachable.text() == "Can't reach")
        #expect(!LibraryServerStatus.signedIn(movies: nil, shows: nil).isProblem)
        #expect(LibraryServerStatus.signedOut.isProblem)
        #expect(LibraryServerStatus.unreachable.isProblem)
    }

    @Test func statusResolve() {
        let counts = JellyfinCounts(movies: 5, shows: 2)
        #expect(LibraryServerStatus.resolve(signedIn: false, lastRequestFailed: true, counts: counts) == .signedOut)
        #expect(LibraryServerStatus.resolve(signedIn: true, lastRequestFailed: true, counts: counts) == .unreachable)
        #expect(LibraryServerStatus.resolve(signedIn: true, lastRequestFailed: false, counts: counts)
            == .signedIn(movies: 5, shows: 2))
        #expect(LibraryServerStatus.resolve(signedIn: true, lastRequestFailed: false, counts: nil)
            == .signedIn(movies: nil, shows: nil))
    }

    @Test func filterRawValues() {
        for filter in [LibrarySourceFilter.all, .addons, .server(42), .server(-7)] {
            #expect(LibrarySourceFilter(rawValue: filter.rawValue) == filter)
        }
        #expect(LibrarySourceFilter(rawValue: "") == .all)
        #expect(LibrarySourceFilter(rawValue: "server:abc") == .all)
    }

    @Test func filterItems() {
        func ids(_ filter: LibrarySourceFilter, _ servers: [LibraryServer]) -> [Int] {
            LibraryServers.filter(items, filter, servers: servers) { $0.source }.map(\.id)
        }
        #expect(ids(.all, servers) == [1, 2, 3, 4])
        #expect(ids(.addons, servers) == [2])
        #expect(ids(.server(10), servers) == [1, 4])
        #expect(ids(.server(20), servers) == [3])
        // A removed server, or no servers at all: the stored choice falls back to All.
        #expect(ids(.server(99), servers) == [1, 2, 3, 4])
        #expect(ids(.addons, []) == [1, 2, 3, 4])
        #expect(LibrarySourceFilter.server(99).resolved(servers: servers) == .all)
        #expect(LibrarySourceFilter.addons.resolved(servers: []) == .all)
    }

    @Test func options() {
        #expect(LibrarySourceFilter.options(servers: []).isEmpty)
        let options = LibrarySourceFilter.options(servers: servers)
        #expect(options.map(\.title) == ["All", "Sources & add-ons", "Living room", "NAS"])
        #expect(options.map(\.filter) == [.all, .addons, .server(10), .server(20)])
    }

    @Test func badge() {
        #expect(LibraryServers.badge(sourceID: 10, servers: servers) == .jellyfin)
        #expect(LibraryServers.badge(sourceID: 20, servers: servers) == .smb)
        #expect(LibraryServers.badge(sourceID: 3, servers: servers) == nil)
        #expect(LibraryServerKind(JellyfinServerKind.emby) == .emby)
        #expect(LibraryServerKind(ShareKind.webdav) == .webdav)
        #expect(LibraryServerKind.webdav.isShare && LibraryServerKind.smb.isShare)
        #expect(!LibraryServerKind.jellyfin.isShare && !LibraryServerKind.emby.isShare)
    }

    @Test func counts() {
        #expect(JellyfinCounts(json: ["MovieCount": 1240, "SeriesCount": 86, "EpisodeCount": 3000])
            == JellyfinCounts(movies: 1240, shows: 86))
        #expect(JellyfinCounts(json: ["SeriesCount": 3]) == JellyfinCounts(movies: 0, shows: 3))
        #expect(JellyfinCounts(json: ["ItemCount": 3]) == nil)
        #expect(JellyfinCounts(json: [1, 2]) == nil)
        #expect(JellyfinPaths.counts(user: "u1") == "/Items/Counts?UserId=u1")
    }
}

/// A server chip shows the server's own library: which libraries, which item types, and the pager over them.
struct ServerLibraryBrowseTests {
    private func library(_ id: String, _ name: String, _ type: String?) -> JellyfinLibrary {
        JellyfinLibrary(id: id, name: name, collectionType: type)
    }

    private func card(_ url: String) -> JellyfinCard {
        JellyfinCard(url: url, title: url, kind: .movie)
    }

    private var libraries: [JellyfinLibrary] {
        [
            library("m", "Movies", "movies"),
            library("t", "TV Shows", "tvshows"),
            library("a", "Anime", "tvshows"),
            library("x", "Mixed", nil),
        ]
    }

    @Test func libraryServerOnlyForMediaServers() {
        let servers = [
            LibraryServer(sourceID: 10, kind: .jellyfin, name: "Mac"),
            LibraryServer(sourceID: 20, kind: .smb, name: "NAS"),
        ]
        #expect(LibraryServers.libraryServer(.server(10), servers: servers)?.name == "Mac")
        #expect(LibraryServers.libraryServer(.server(20), servers: servers) == nil)
        #expect(LibraryServers.libraryServer(.server(99), servers: servers) == nil)
        #expect(LibraryServers.libraryServer(.all, servers: servers) == nil)
        #expect(LibraryServers.libraryServer(.addons, servers: servers) == nil)
    }

    @Test func sectionAndTypes() {
        #expect(ServerLibraryBrowse.section(anime: true, shelf: "Movies") == .anime)
        #expect(ServerLibraryBrowse.section(anime: false, shelf: "All") == .moviesAndShows)
        #expect(ServerLibraryBrowse.section(anime: false, shelf: "Movies") == .movies)
        #expect(ServerLibraryBrowse.section(anime: false, shelf: "Shows") == .shows)
        #expect(ServerLibrarySection.moviesAndShows.itemTypes == ["Movie", "Series"])
        #expect(ServerLibrarySection.movies.itemTypes == ["Movie"])
        #expect(ServerLibrarySection.shows.itemTypes == ["Series"])
        #expect(ServerLibrarySection.anime.itemTypes == ["Series"])
    }

    @Test func parents() {
        #expect(ServerLibraryBrowse.parents(libraries, section: .anime) == ["a"])
        #expect(ServerLibraryBrowse.parents(libraries, section: .moviesAndShows) == ["m", "t", "x"])
        #expect(ServerLibraryBrowse.parents(libraries, section: .movies) == ["m", "x"])
        #expect(ServerLibraryBrowse.parents(libraries, section: .shows) == ["t", "x"])
        // No anime library: every show library; only anime libraries: Movies & TV keeps them.
        let plain = [library("m", "Movies", "movies"), library("t", "Shows", "tvshows")]
        #expect(ServerLibraryBrowse.parents(plain, section: .anime) == ["t"])
        let onlyAnime = [library("a", "アニメ", "tvshows")]
        #expect(ServerLibraryBrowse.parents(onlyAnime, section: .shows) == ["a"])
        #expect(ServerLibraryBrowse.parents([], section: .movies).isEmpty)
    }

    @Test func pagerWalksLibraries() {
        var pager = ServerLibraryPager(parents: ["a", "b"])
        #expect(pager.next?.parent == "a" && pager.next?.start == 0)
        pager.receive([card("1"), card("2")], total: 3)
        #expect(pager.next?.parent == "a" && pager.next?.start == 2)
        pager.receive([card("3")], total: 3)
        #expect(pager.next?.parent == "b" && pager.next?.start == 0)
        // A title in two libraries shows once; an empty page ends that library.
        pager.receive([card("3"), card("4")], total: 10)
        pager.receive([], total: 10)
        #expect(pager.isComplete && pager.next == nil)
        #expect(pager.cards.map(\.url) == ["1", "2", "3", "4"])
        pager.receive([card("5")], total: 1)
        #expect(pager.cards.count == 4)
    }

    @Test func pagerStopsOnError() {
        var pager = ServerLibraryPager(parents: ["a", "b"])
        pager.stop()
        #expect(pager.isComplete)
        #expect(ServerLibraryPager(parents: []).isComplete)
    }

    @Test func itemsPath() {
        #expect(JellyfinPaths.items(user: "u", parent: "p", types: ["Movie", "Series"], start: 60)
            == "/Users/u/Items?ParentId=p&IncludeItemTypes=Movie,Series&Recursive=true&SortBy=SortName"
            + "&SortOrder=Ascending&Fields=ProductionYear&StartIndex=60&Limit=60")
    }
}
