import Foundation
import MangaCore
import Testing

struct RepositoryLinkCheckTests {
    private func data(_ text: String) -> Data {
        Data(text.utf8)
    }

    @Test func protobufIndexIsMihonFromTheAddress() {
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/owner/extensions/raw/repo/index.pb") == .mihonManga)
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/owner/aniyomi-extensions") == .aniyomi)
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/owner/aniyomi-extensions/raw/main/index.pb") == .aniyomi)
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/owner/manga/index.min.json") == nil)
    }

    @Test func gzipBodyIsMihonsStoreIndex() {
        let body = Data([0x1F, 0x8B, 0x08, 0x00])
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/repo/index", body: body) == .mihonManga)
    }

    @Test func repoJsonWithIndexV2IsMihon() {
        let json = #"{"index_v2":"https://example.invalid/repo/index.pb","meta":{"name":"E","website":"https://example.invalid","signingKeyFingerprint":"00"}}"#
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/repo/repo.json", body: data(json)) == .mihonManga)
    }

    @Test func animeExtensionIndexIsAniyomi() {
        let json = #"[{"name":"A","pkg":"eu.kanade.tachiyomi.animeextension.en.a","apk":"a.apk","lang":"en"}]"#
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/repo/index.min.json", body: data(json)) == .aniyomi)
    }

    @Test func outdatedAppPlaceholderIsAniyomi() {
        let json = #"[{"name":"Outdated","pkg":"eu.kanade.tachiyomi.extension.all.animiru","apk":"x.apk"}]"#
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/repo/index.min.json", body: data(json)) == .aniyomi)
    }

    @Test func mangaExtensionIndexIsMihon() {
        let json = #"[{"name":"M","pkg":"eu.kanade.tachiyomi.extension.en.m","apk":"m.apk","lang":"en"}]"#
        #expect(RepositoryLinkCheck.kind(url: "https://example.invalid/repo/index.min.json", body: data(json)) == .mihonManga)
    }

    @Test func otherResponsesAreUnusable() {
        let url = "https://example.invalid/repo/index.json"
        #expect(RepositoryLinkCheck.kind(url: url, body: nil) == .unusable)
        #expect(RepositoryLinkCheck.kind(url: url, body: data("<!doctype html><html></html>")) == .unusable)
        #expect(RepositoryLinkCheck.kind(url: url, body: data(#"{"hello":"world"}"#)) == .unusable)
        #expect(RepositoryLinkCheck.kind(url: url, body: data(#"[{"name":"x"}]"#)) == .unusable)
    }

    @Test func messagesExplainAndHint() {
        #expect(RepositoryLinkCheck.message(.aniyomi, field: .media).contains("Aniyomi"))
        #expect(RepositoryLinkCheck.message(.mihonManga, field: .manga).contains("Suwayomi"))
        #expect(RepositoryLinkCheck.message(.unusable, field: .plugins).hasSuffix(RepositoryLinkCheck.hint(.plugins)))
    }
}
