import Foundation
@testable import MediaCore
import Testing

/// `docs/stream-picker.md`: chips, Best match and collapsed groups.
struct StreamPickerTests {
    private func stream(
        _ quality: String?,
        label: String = "Add-on",
        kind: StreamKind = .unknown,
        lang: String? = nil
    ) -> MediaStream {
        MediaStream(url: "https://example.invalid/\(UUID().uuidString)", quality: quality, label: label, kind: kind,
                    audioLang: lang)
    }

    @Test func qualityBuckets() {
        #expect(StreamPicker.quality("2160p HDR") == .uhd)
        #expect(StreamPicker.quality("4K") == .uhd)
        #expect(StreamPicker.quality("UHD") == .uhd)
        #expect(StreamPicker.quality("1080p") == .fullHD)
        #expect(StreamPicker.quality("720") == .hd)
        #expect(StreamPicker.quality("480p") == .other)
        #expect(StreamPicker.quality("auto") == .other)
        #expect(StreamPicker.quality(nil) == .other)
    }

    @Test func debridIsReadFromTheAddonText() {
        #expect(StreamPicker.isDebrid("[RD+] Seeder 1080p"))
        #expect(StreamPicker.isDebrid("TB ⚡ Show S01E01"))
        #expect(StreamPicker.isDebrid("AllDebrid"))
        #expect(!StreamPicker.isDebrid("Show S01E01 1080p WEB-DL"))
        #expect(!StreamPicker.isDebrid("Server HD-1"))
    }

    @Test func versionsFromKindAndText() {
        #expect(StreamPicker.versions(stream("1080p", kind: .sub)) == [.sub])
        #expect(StreamPicker.versions(stream("1080p", label: "English Dub", kind: .unknown)) == [.dub])
        #expect(StreamPicker.versions(stream("1080p", label: "Dual Audio", kind: .sub)) == [.sub, .dub])
        #expect(StreamPicker.versions(stream("1080p", kind: .raw)).isEmpty)
    }

    @Test func facetsShowOnlyWithTwoValues() {
        let one = StreamPicker.facets([
            StreamPicker.Facts(quality: .fullHD, kind: .web, languages: ["Japanese"], text: "a"),
            StreamPicker.Facts(quality: .fullHD, kind: .web, languages: ["Japanese"], text: "b"),
        ])
        #expect(one.isEmpty)
        let many = StreamPicker.facets([
            StreamPicker.Facts(quality: .other, kind: .p2p, languages: ["English"], versions: [.dub], text: ""),
            StreamPicker.Facts(quality: .uhd, kind: .web, languages: ["Japanese"], versions: [.sub], text: ""),
            StreamPicker.Facts(quality: .fullHD, kind: .debrid, languages: ["Japanese", "English"], text: ""),
            StreamPicker.Facts(quality: .fullHD, kind: .web, languages: ["Japanese"], text: ""),
        ])
        #expect(many.qualities == [.uhd, .fullHD, .other])
        #expect(many.kinds == [.web, .debrid, .p2p])
        #expect(many.languages == ["Japanese", "English"])
        #expect(many.versions == [.sub, .dub])
    }

    @Test func chipsAreOrWithinAFacetAndAcrossFacets() {
        var selection = StreamPicker.Selection()
        let uhdWeb = StreamPicker.Facts(quality: .uhd, kind: .web, languages: ["English"], versions: [.sub], text: "")
        let hdP2P = StreamPicker.Facts(quality: .hd, kind: .p2p, versions: [.sub, .dub], text: "")
        #expect(selection.allows(uhdWeb) && selection.allows(hdP2P))
        selection.qualities = [.uhd, .hd]
        #expect(selection.allows(uhdWeb) && selection.allows(hdP2P))
        selection.kinds = [.p2p]
        #expect(!selection.allows(uhdWeb) && selection.allows(hdP2P))
        selection.versions = [.dub]
        #expect(selection.allows(hdP2P))
        selection.languages = ["English"]
        #expect(!selection.allows(hdP2P))
    }

    @Test func bestMatchIsPlaysFirstAllowedStream() {
        let order = [
            StreamPicker.Facts(quality: .uhd, kind: .web, text: "first"),
            StreamPicker.Facts(quality: .fullHD, kind: .p2p, text: "second"),
        ]
        var selection = StreamPicker.Selection()
        #expect(StreamPicker.bestMatch(order, facts: { $0 }, selection: selection)?.text == "first")
        selection.kinds = [.p2p]
        #expect(StreamPicker.bestMatch(order, facts: { $0 }, selection: selection)?.text == "second")
        selection.qualities = [.hd]
        #expect(StreamPicker.bestMatch(order, facts: { $0 }, selection: selection) == nil)
    }

    @Test func groupsCollapseToThreeAndSearchWhenLarge() {
        let small = (0 ..< 5).map { StreamPicker.Facts(quality: .fullHD, kind: .web, text: "stream \($0)") }
        let collapsed = StreamPicker.visible(small, facts: { $0 }, selection: .init(), expanded: false)
        #expect(collapsed.rows.map(\.text) == ["stream 0", "stream 1", "stream 2"])
        #expect(collapsed.matching == 5 && collapsed.canExpand && !collapsed.searchable)
        #expect(StreamPicker.visible(small, facts: { $0 }, selection: .init(), expanded: true).rows.count == 5)

        let huge = (0 ..< 2000).map { index in
            StreamPicker.Facts(quality: index % 2 == 0 ? .uhd : .hd, kind: .p2p, text: "Show S01E\(index) x265")
        }
        var selection = StreamPicker.Selection()
        selection.qualities = [.uhd]
        let searched = StreamPicker.visible(huge, facts: { $0 }, selection: selection, expanded: true, query: "e12 X265")
        #expect(searched.searchable && searched.matching == 1000)
        #expect(searched.rows.map(\.text) == ["show s01e12 x265", "show s01e120 x265", "show s01e122 x265",
                                              "show s01e124 x265", "show s01e126 x265", "show s01e128 x265"]
            + (1200 ..< 1300).filter { $0 % 2 == 0 }.map { "show s01e\($0) x265" })
        // The query applies only to an expanded group.
        #expect(StreamPicker.visible(huge, facts: { $0 }, selection: selection, expanded: false, query: "e12").rows
            .count == 3)
    }

    @Test func aGroupTheFiltersEmptyIsReported() {
        let items = [StreamPicker.Facts(quality: .hd, kind: .web, text: "")]
        var selection = StreamPicker.Selection()
        selection.qualities = [.uhd]
        let visible = StreamPicker.visible(items, facts: { $0 }, selection: selection, expanded: false)
        #expect(visible.filteredOut && visible.rows.isEmpty && !visible.canExpand)
        #expect(!StreamPicker.visible([StreamPicker.Facts](), facts: { $0 }, selection: selection, expanded: false)
            .filteredOut)
    }

    @Test func providersGroupInFirstSeenOrder() {
        #expect(StreamPicker.provider("TestMedia · HD-1") == "TestMedia")
        #expect(StreamPicker.provider("Seeder") == "Seeder")
        #expect(StreamPicker.provider(nil) == "Streams")
        let groups = StreamPicker.groups(["B · 1", "A · 1", "B · 2", "C"], key: StreamPicker.provider)
        #expect(groups.map(\.name) == ["B", "A", "C"])
        #expect(groups.first?.items == ["B · 1", "B · 2"])
    }

    @Test func addonPicks() {
        let torrent = StremioTorrent(
            infoHash: String(repeating: "a", count: 40),
            quality: "2160p",
            addonName: "Seeder",
            detail: "Show S01E01 Dual Audio"
        )
        let p2p = StreamPicker.facts(.torrent(torrent), anime: true)
        #expect(p2p.kind == .p2p && p2p.quality == .uhd && p2p.versions == [.sub, .dub])
        #expect(StreamPicker.facts(.torbox(torrent), anime: false).kind == .debrid)
        let web = StremioPlayable(stream: stream("720p", label: "Comet"), detail: "[RD+] Show S01E01")
        #expect(StreamPicker.facts(.web(web), anime: false).kind == .debrid)
    }

    @Test func factsOfAWebStream() {
        let facts = StreamPicker.facts(
            stream("1080p", label: "Seeder", kind: .sub, lang: "ja"),
            text: ["[RD+] Show S01E01"],
            anime: true
        )
        #expect(facts.quality == .fullHD && facts.kind == .debrid && facts.languages == ["Japanese"])
        #expect(facts.versions == [.sub])
        #expect(StreamPicker.facts(stream("720p", kind: .sub), text: [], anime: false).versions.isEmpty)
    }
}
