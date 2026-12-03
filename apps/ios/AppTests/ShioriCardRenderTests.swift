import CoreGraphics
import Foundation
import ImageIO
import os
import Testing
import UIKit
@testable import Tachiyomi

/// Rendered cards for Discord (backend/README.md v7 "Rendered cards") and packs without ornaments.
struct ShioriCardRenderTests {
    private let config = FriendsConfig(baseURL: URL(string: "https://x.supabase.co")!, key: "anon")

    private func client(_ transport: FakeFriendsTransport) -> FriendsClient {
        FriendsClient(
            config: config,
            transport: transport,
            storage: MemorySessionStorage(FriendsSession(
                accessToken: "t",
                refreshToken: "r",
                expiresAt: Date().addingTimeInterval(3000),
                userID: "U1"
            ))
        )
    }

    private func body(_ request: URLRequest?) -> [String: Any] {
        request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    // MARK: Client

    @Test func renderUploadsWithUpsertThenRecordsThePath() async throws {
        let transport = FakeFriendsTransport { request, _ in
            request.httpMethod == "PATCH" ? (204, "") : (200, #"{"Key":"card-renders/u1/c1.png"}"#)
        }
        let path = try await client(transport).uploadCardRender(cardID: "C1", png: Data([1, 2, 3]))
        #expect(path == "u1/c1.png")
        let requests = transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].httpMethod == "POST")
        #expect(requests[0].url?.path == "/storage/v1/object/card-renders/u1/c1.png")
        #expect(requests[0].value(forHTTPHeaderField: "x-upsert") == "true")
        #expect(requests[0].value(forHTTPHeaderField: "Content-Type") == "image/png")
        #expect(requests[0].httpBody == Data([1, 2, 3]))
        #expect(requests[1].httpMethod == "PATCH")
        #expect(requests[1].url?.path == "/rest/v1/cards")
        #expect(requests[1].url?.query == "id=eq.C1")
        #expect(requests[1].value(forHTTPHeaderField: "Prefer") == "return=minimal")
        let sent = body(requests[1])
        #expect(sent["render_path"] as? String == "u1/c1.png")
        #expect((sent["render_updated_at"] as? String).flatMap(FriendsJSON.parseDate) != nil)
        #expect(Set(sent.keys) == ["render_path", "render_updated_at"])
    }

    @Test func renderColumnsDecode() throws {
        let json = """
        [{"id":"c1","owner":"u1","serial":1,"grade":"R","theme":"action","effects":[],"card_name":"N",
        "flavor":"F","stats":{"power":1,"aura":1,"drama":1},"series_title":"S","art_path":"u1/a.jpg",
        "created_at":"2026-11-12T10:00:00+00:00","season":1,"favorite":false,"frame_status":"ready",
        "frame_path":"c1.png","frame_ready_at":"2026-11-12T10:01:00+00:00","render_path":"u1/c1.png",
        "render_updated_at":"2026-11-12T10:00:30.5+00:00"}]
        """
        let card = try #require(try FriendsJSON.decoder().decode([ShioriCard].self, from: Data(json.utf8)).first)
        #expect(card.renderPath == "u1/c1.png")
        #expect(card.renderUpdatedAt != nil && card.frameReadyAt != nil)
        #expect(CardStore.renderIsStale(card)) // rendered before the frame was ready
    }

    // MARK: Catch-up rule

    @Test func onlyRendersOlderThanAReadyFrameAreStale() {
        var card = ShioriCardsTests.card("c1")
        #expect(!CardStore.renderIsStale(card)) // no frame
        card.frameStatusCode = "ready"
        card.framePath = "c1.png"
        card.frameReadyAt = Date(timeIntervalSince1970: 1000)
        #expect(CardStore.renderIsStale(card)) // no render yet
        card.renderPath = "u1/c1.png"
        card.renderUpdatedAt = Date(timeIntervalSince1970: 900)
        #expect(CardStore.renderIsStale(card))
        card.renderUpdatedAt = Date(timeIntervalSince1970: 1100)
        #expect(!CardStore.renderIsStale(card))
        card.frameStatusCode = "failed"
        card.renderUpdatedAt = nil
        #expect(!CardStore.renderIsStale(card))
    }

    /// An uploaded render is recorded beside the album, not in it: an album change makes the
    /// hub's lazy grid re-measure and jump while scrolled, and the catch-up uploads card after card.
    @MainActor
    @Test func notedRendersLeaveTheAlbumAloneAndEndTheCatchUp() {
        let store = CardStore(service: { nil }, me: { "u1" })
        var card = ShioriCardsTests.card("c1")
        card.frameStatusCode = "ready"
        card.framePath = "c1.png"
        card.frameReadyAt = Date(timeIntervalSince1970: 1000)
        #expect(CardStore.renderIsStale(store.withNotedRender(card)))

        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = store.album
            _ = store.feed
        } onChange: {
            changed.withLock { $0 = true }
        }
        store.noteRender("u1/c1.png", at: Date(timeIntervalSince1970: 2000), cardID: "c1")
        #expect(!changed.withLock { $0 })

        let noted = store.withNotedRender(card)
        #expect(noted.renderPath == "u1/c1.png")
        #expect(!CardStore.renderIsStale(noted))
        // The server's newer columns win over the note.
        card.renderPath = "u1/c1-new.png"
        card.renderUpdatedAt = Date(timeIntervalSince1970: 3000)
        #expect(store.withNotedRender(card).renderPath == "u1/c1-new.png")
    }

    // MARK: Store upload

    @MainActor
    @Test func myCardIsRenderedAt1080AndUploadedOnce() async throws {
        let pack = try #require(CardPack.bundled)
        let transport = FakeFriendsTransport { request, _ in
            request.httpMethod == "PATCH" ? (204, "") : (200, "{}")
        }
        let api = client(transport)
        let store = CardStore(service: { api }, me: { "u1" })
        var card = ShioriCardsTests.card("c1", grade: .epic)
        card.artPath = "u1/\(UUID().uuidString.lowercased()).jpg"
        let art = UIGraphicsImageRenderer(size: CGSize(width: 143, height: 203)).jpegData(withCompressionQuality: 0.8) {
            UIColor.systemTeal.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 143, height: 203))
        }
        await store.images.store(art, bucket: CardBucket.art, path: card.artPath)

        #expect(await store.uploadRender(card, pack: pack))
        let requests = transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "PATCH"])
        #expect(requests[0].url?.path == "/storage/v1/object/card-renders/u1/c1.png")
        let png = try #require(requests[0].httpBody)
        #expect(png.count <= CardRenderExport.maxBytes)
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1080 && image.height == 1512)
        #expect(image.alphaInfo != .none && image.alphaInfo != .noneSkipLast) // transparent corners
        #expect(body(requests[1])["render_path"] as? String == "u1/c1.png")

        // The same card and frame isn't uploaded twice in a session; other players' cards never.
        #expect(await !store.uploadRender(card, pack: pack))
        var rival = card
        rival.id = "c2"
        rival.owner = "u2"
        #expect(await !store.uploadRender(rival, pack: pack))
        #expect(transport.requests.count == 2)
    }

    // MARK: Packs without ornaments

    private static func manifestWithoutOrnaments() throws -> CardManifest {
        let json = ShioriCardsTests.manifestJSON
            .replacingOccurrences(of: #""ornament": "themes/action/ornament.png", "#, with: "")
        return try JSONDecoder().decode(CardManifest.self, from: Data(json.utf8))
    }

    @Test func manifestsWithoutOrnamentsDecodeAndSkipTheLayer() throws {
        let manifest = try Self.manifestWithoutOrnaments()
        #expect(manifest.theme(.action)?.ornament == nil)
        #expect(manifest.theme(.action)?.emblem == "themes/action/emblem.png")
        let layers = CardLayerPlan.layers(effects: [], manifest: manifest, theme: .action)
        #expect(!layers.contains(.ornament))
        #expect(layers == [.base, .art, .frame, .emblem, .badge, .scrim, .text, .wordmark])

        let full = try ShioriCardsTests.manifest()
        #expect(CardLayerPlan.layers(effects: [], manifest: full, theme: .action).contains(.ornament))
    }

    @Test func aPackWithoutOrnamentsRenders() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let json = ShioriCardsTests.manifestJSON
            .replacingOccurrences(of: #""ornament": "themes/action/ornament.png", "#, with: "")
        try Data(json.utf8).write(to: folder.appendingPathComponent("manifest.json"))
        let pack = try CardPack(root: folder)
        let face = CardFace(card: ShioriCardsTests.card("c1"), zone: .gmt)
        let image = CardRenderer.render(face, art: nil, pack: pack, scale: 0.1)
        #expect(image.size == CGSize(width: 150, height: 210))
    }
}
