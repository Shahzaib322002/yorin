import MediaCore
import Testing

struct WatchSourceKindTests {
    @Test func everyKindFromItsChoiceKey() {
        #expect(WatchSourceKind.kind(forChoiceKey: "addons") == .stremio)
        #expect(WatchSourceKind.kind(forChoiceKey: "addon:abc") == .cloudStream)
        #expect(WatchSourceKind.kind(forChoiceKey: "source:7", isLocalSource: true) == .aniyomi)
        #expect(WatchSourceKind.kind(forChoiceKey: "source:7") == .extensionSource)
        #expect(WatchSourceKind.kind(forChoiceKey: "other") == nil)
    }

    @Test func labelsAreShortAndDistinct() {
        let labels = WatchSourceKind.allCases.map(\.label)
        #expect(labels == ["Aniyomi", "CloudStream", "Stremio", "Extension"])
        #expect(Set(labels).count == labels.count)
    }

    @Test func spokenReadsTheKindAfterTheName() {
        #expect(WatchSourceKind.spoken(name: "AnimeUnity", kind: .cloudStream) == "AnimeUnity, CloudStream")
        #expect(WatchSourceKind.spoken(name: "All sources", kind: nil) == "All sources")
    }
}
