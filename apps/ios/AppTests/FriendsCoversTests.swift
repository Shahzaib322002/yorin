import Foundation
import MangaData
import Testing
import UIKit
@testable import Tachiyomi

/// Shared cover thumbnails (backend/README.md, "v4").
struct FriendsCoverPathTests {
    private let base = URL(string: "https://x.supabase.co")!
    private let key = "80f68ee5e91633713878aea2a16fa352"

    @Test func pathsAndURLs() {
        #expect(FriendsCoverPath.isValidKey(key))
        #expect(!FriendsCoverPath.isValidKey(key.uppercased()))
        #expect(!FriendsCoverPath.isValidKey("80f68ee5"))
        #expect(!FriendsCoverPath.isValidKey(String(key.dropLast()) + "g"))
        #expect(FriendsCoverPath.objectPath(key) == "covers/\(key).jpg")
        #expect(FriendsCoverPath.publicURL(base: base, key: key)
            == "https://x.supabase.co/storage/v1/object/public/covers/\(key).jpg")
        #expect(FriendsCoverPath.publicURL(base: base, key: key, version: "abcd1234").hasSuffix(".jpg?v=abcd1234"))
        // SHA-256("abc") starts with ba7816bf.
        #expect(FriendsCoverPath.version(of: Data("abc".utf8)) == "ba7816bf")
    }

    @Test func candidatesTryTheSharedThumbnailFirst() {
        let shared = FriendsCoverPath.publicURL(base: base, key: key, version: "1")
        let derived = FriendsCoverPath.publicURL(base: base, key: key)
        #expect(FriendsCoverPath.candidates(key: key, coverURL: shared, base: base) == [shared])
        #expect(FriendsCoverPath.candidates(key: key, coverURL: "https://site/c.jpg", base: base)
            == [derived, "https://site/c.jpg"])
        #expect(FriendsCoverPath.candidates(key: nil, coverURL: "https://site/c.jpg", base: base)
            == ["https://site/c.jpg"])
        #expect(FriendsCoverPath.candidates(key: key, coverURL: nil, base: nil).isEmpty)
        #expect(FriendsCoverPath.candidates(key: "bad", coverURL: nil, base: base).isEmpty)
    }

    @Test func placeholderInitialsAndHue() {
        #expect(FriendsCoverPath.initials("one piece") == "OP")
        #expect(FriendsCoverPath.initials("Kaguya-sama: Love is War") == "KS")
        #expect(FriendsCoverPath.initials("Berserk") == "B")
        #expect(FriendsCoverPath.initials("!!!").isEmpty)
        let hue = FriendsCoverPath.hue("Frieren")
        #expect((0 ..< 1).contains(hue))
        #expect(hue == FriendsCoverPath.hue("Frieren"))
    }

    @Test func needsUploadWhenNewOrChanged() {
        var state = CoverUploadState()
        #expect(state.needsUpload(key: key, fingerprint: "https://a"))
        state.entries[key] = .init(fingerprint: "https://a", url: "u")
        #expect(!state.needsUpload(key: key, fingerprint: "https://a"))
        #expect(state.needsUpload(key: key, fingerprint: "file:///custom/1?v=2"))
        #expect(state.url(for: key) == "u")
    }

    @Test func feedRowsCarryTheSeriesKey() throws {
        let json = #"[{"user_id":"u","read_at":"2026-11-12T10:00:00Z","series_title":"T","cover_url":null,"#
            + #""chapter_name":"c","chapter_number":1,"source_name":null,"series_key":"k"}]"#
        let rows = try FriendsJSON.decoder().decode([FeedRow].self, from: Data(json.utf8))
        #expect(rows.first?.seriesKey == "k")
    }
}

/// Records uploads.
private actor FakeCoverUploads: CoverUploadService {
    var keys: [String] = []
    var fail = false

    func uploadCover(key: String, jpeg: Data) throws -> String {
        if fail {
            throw FriendsError.invalidResponse
        }
        keys.append(key)
        return "https://x/\(key).jpg?v=\(FriendsCoverPath.version(of: jpeg))"
    }

    func failing() {
        fail = true
    }
}

struct CoverPublisherTests {
    private func file() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("covers-\(UUID().uuidString).json")
    }

    private static func image(width: CGFloat, height: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    @Test func thumbnailsAreAtMost300Wide() throws {
        let big = try #require(CoverPublisher.thumbnail(Self.image(width: 600, height: 900)))
        let decoded = try #require(UIImage(data: big))
        #expect(decoded.size.width * decoded.scale == 300)
        #expect(decoded.size.height * decoded.scale == 450)
        let smallData = try #require(CoverPublisher.thumbnail(Self.image(width: 100, height: 150)))
        let small = try #require(UIImage(data: smallData))
        #expect(small.size.width * small.scale == 100)
    }

    @Test func uploadsOnlyNewOrChangedCovers() async {
        let key1 = String(repeating: "a", count: 32)
        let key2 = String(repeating: "b", count: 32)
        let publisher = CoverPublisher(file: file()) { _, _ in Self.image(width: 60, height: 90) }
        let uploads = FakeCoverUploads()
        let first = await publisher.publish([
            CoverCandidate(key: key1, localURL: "https://a"),
            CoverCandidate(key: key1, localURL: "https://a"),
            CoverCandidate(key: "not-a-key", localURL: "https://c"),
        ], service: uploads)
        #expect(first[key1]?.hasPrefix("https://x/\(key1).jpg?v=") == true)
        #expect(await uploads.keys == [key1])
        let second = await publisher.publish([
            CoverCandidate(key: key1, localURL: "https://a"),
            CoverCandidate(key: key2, localURL: "https://b"),
        ], service: uploads)
        #expect(second[key1] == first[key1])
        #expect(await uploads.keys == [key1, key2])
        _ = await publisher.publish([CoverCandidate(key: key1, localURL: "file:///custom?v=2")], service: uploads)
        #expect(await uploads.keys == [key1, key2, key1])
    }

    @Test func failedUploadsKeepTheOriginalAndRetry() async {
        let key = String(repeating: "c", count: 32)
        let publisher = CoverPublisher(file: file()) { _, _ in throw URLError(.badServerResponse) }
        let uploads = FakeCoverUploads()
        #expect(await publisher.publish([CoverCandidate(key: key, localURL: "https://a")], service: uploads).isEmpty)
        #expect(await publisher.uploaded().needsUpload(key: key, fingerprint: "https://a"))
        let rows = [ReadRow(
            clientID: "c", readAt: Date(), seriesKey: key, seriesTitle: "T", coverURL: "https://orig",
            sourceName: nil, chapterName: nil, chapterNumber: nil, genres: [], durationS: 0
        )]
        #expect(ReadUploadBuilder.withCovers(rows, [:]).first?.coverURL == "https://orig")
        #expect(ReadUploadBuilder.withCovers(rows, [key: "https://shared"]).first?.coverURL == "https://shared")
    }

    @Test func coverSeriesAreTheRowsDistinctSeries() {
        let entry = { (url: String, chapter: String) in
            ReadChapterEntry(
                sourceID: 1, sourceName: nil, mangaURL: url, mangaTitle: "T", thumbnailURL: "https://t\(url)",
                genre: nil, chapterURL: chapter, chapterName: "c", chapterNumber: 1, lastRead: 5, timeRead: 60000
            )
        }
        let entries = [entry("/a", "/1"), entry("/a", "/2"), entry("/b", "/1")]
        let rows = entries.compactMap { ReadUploadBuilder.row($0) }
        let series = ReadUploadBuilder.coverSeries(entries, rows: Array(rows.prefix(2)))
        #expect(series.map(\.mangaURL) == ["/a"])
        #expect(series.first?.key == FriendsHash.seriesKey(sourceID: 1, mangaURL: "/a"))
        #expect(series.first?.thumbnailURL == "https://t/a")
    }

    @Test func clientUploadsToTheCoversBucket() async throws {
        let config = try FriendsConfig(baseURL: #require(URL(string: "https://x.supabase.co")), key: "anon")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let storage = MemorySessionStorage(FriendsSession(
            accessToken: "t", refreshToken: "r", expiresAt: now.addingTimeInterval(3000), userID: "me"
        ))
        let transport = FakeFriendsTransport { _, _ in (200, #"{"Key":"covers/x.jpg"}"#) }
        let client = FriendsClient(config: config, transport: transport, storage: storage, now: { now })
        let key = String(repeating: "d", count: 32)
        let url = try await client.uploadCover(key: key, jpeg: Data("abc".utf8))
        #expect(url == "https://x.supabase.co/storage/v1/object/public/covers/\(key).jpg?v=ba7816bf")
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/storage/v1/object/covers/\(key).jpg")
        #expect(request.value(forHTTPHeaderField: "x-upsert") == "true")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
        await #expect(throws: FriendsError.invalidResponse) { try await client.uploadCover(key: "x", jpeg: Data()) }
    }
}
