import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
@testable import Tachiyomi

/// AI card edits (frame_style "edit"): the image is the whole card (scene, gem, name, flavor);
/// the app draws nothing over it.
struct ShioriCardEditTests {
    private static func decode(_ style: String?) throws -> ShioriCard {
        let extra = style.map { #","frame_style":"\#($0)""# } ?? ""
        let json = """
        [{"id":"c1","owner":"u1","serial":1,"grade":"S","theme":"action","effects":[],"card_name":"N",
        "flavor":"F","stats":{"power":1,"aura":1,"drama":1},"series_title":"S","art_path":"u1/a.jpg",
        "created_at":"2026-11-12T10:00:00+00:00","season":1,"favorite":false,"frame_status":"ready",
        "frame_path":"c1.png"\(extra)}]
        """
        return try #require(try FriendsJSON.decoder().decode([ShioriCard].self, from: Data(json.utf8)).first)
    }

    private static func card(_ grade: CardGrade, style: String?, status: String = "ready") -> ShioriCard {
        var card = ShioriCardsTests.card("c1", grade: grade)
        card.effects = ["ember_particles", "aura_glow", "holo_rainbow", "foil_noise"]
        card.frameStatusCode = status
        card.framePath = "c1.png"
        card.frameStyleCode = style
        return card
    }

    // MARK: Decoding

    @Test func frameStyleDecodesAndToleratesMissingOrUnknown() throws {
        #expect(try Self.decode("edit").frameStyle == .edit)
        #expect(try Self.decode("edit").isCardEdit)
        #expect(try Self.decode("border").frameStyle == .border)
        #expect(try Self.decode(nil).frameStyle == .border)
        #expect(try Self.decode(nil).frameStyleCode == nil)
        #expect(try Self.decode("sparkly").frameStyle == .border)
        #expect(try !Self.decode("sparkly").isCardEdit)
        #expect(!Self.card(.secret, style: "edit", status: "pending").isCardEdit)
    }

    // MARK: Layer plan

    @Test func editCardsShineMoreByGrade() throws {
        let manifest = try ShioriCardsTests.manifest()
        // Mythic and Secret: their own picked effects, then the holo and foil.
        for grade in [CardGrade.mythic, .secret] {
            var card = Self.card(grade, style: "edit")
            // `star_dust` isn't in the test pack, so it's skipped; the holo is never doubled.
            card.effects = ["ember_particles", "holo_rainbow", "star_dust", "aura_glow"]
            let face = CardFace(card: card, zone: .gmt)
            let expected: [CardLayer] = [
                .backdrop, .customFrame, .effect("ember_particles"), .effect("aura_glow"),
                .effect("holo_rainbow"), .effect("foil_noise"),
            ]
            #expect(CardLayerPlan.layers(for: face, manifest: manifest, customFrame: true) == expected)
            #expect(CardRenderer.plan(face, manifest: manifest, customFrame: true, animation: false) == expected)
        }
        // Legendary: the holo and foil, no picked effects.
        let legendary = CardFace(card: Self.card(.legendary, style: "edit"), zone: .gmt)
        #expect(CardLayerPlan.layers(for: legendary, manifest: manifest, customFrame: true) == [
            .backdrop, .customFrame, .effect("holo_rainbow"), .effect("foil_noise"),
        ])
        #expect(CardLayerPlan.editEffectOpacity(legendary, effect: "holo_rainbow", customFrame: true) == 1)
        // Epic: a faint holo only (40 % of the manifest's opacity), no foil.
        let epic = CardFace(card: Self.card(.epic, style: "edit"), zone: .gmt)
        #expect(CardLayerPlan.layers(for: epic, manifest: manifest, customFrame: true) == [
            .backdrop, .customFrame, .effect("holo_rainbow"),
        ])
        #expect(CardRenderer.plan(epic, manifest: manifest, customFrame: true, animation: false) == [
            .backdrop, .customFrame, .effect("holo_rainbow"),
        ])
        #expect(CardLayerPlan.editEffectOpacity(epic, effect: "holo_rainbow", customFrame: true) == 0.4)
        // Not an AI card (no image yet): the pack plan at full opacity.
        #expect(CardLayerPlan.editEffectOpacity(epic, effect: "holo_rainbow", customFrame: false) == 1)
        // Common, Uncommon and Rare: no holo or foil.
        for grade in [CardGrade.common, .uncommon, .rare] {
            let face = CardFace(card: Self.card(grade, style: "edit"), zone: .gmt)
            #expect(CardLayerPlan.layers(for: face, manifest: manifest, customFrame: true) == [
                .backdrop, .customFrame,
            ])
        }
        // The 2:3 AI image is aspect-fitted: the card's full height, centred, over its backdrop.
        let rect = CardGeometry.editRect(CGSize(width: 1024, height: 1536), canvas: CGSize(width: 1500, height: 2100))
        #expect(rect == CGRect(x: 50, y: 0, width: 1400, height: 2100))
    }

    @Test func borderAndPendingEditsKeepTheirPlans() throws {
        let manifest = try ShioriCardsTests.manifest()
        let border = CardFace(card: Self.card(.secret, style: "border"), zone: .gmt)
        #expect(CardLayerPlan.layers(for: border, manifest: manifest, customFrame: true) == [
            .customFrame, .emblem, .badge, .scrim, .text, .wordmark,
            .effect("aura_glow"), .effect("holo_rainbow"), .effect("foil_noise"),
        ])
        // No image yet (pending, or not downloaded): the pack frame.
        let edit = CardFace(card: Self.card(.secret, style: "edit"), zone: .gmt)
        let plan = CardLayerPlan.layers(for: edit, manifest: manifest, customFrame: false)
        #expect(plan.first == .base && plan.contains(.text) && plan.contains(.frame))
    }

    // MARK: Render upload

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        data.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            ctx?.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        }
        return data
    }

    private static func solid(_ color: UIColor, _ size: CGSize) -> Data {
        UIGraphicsImageRenderer(size: size).pngData {
            color.setFill()
            $0.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// The 1080 × 1512 upload of a card whose frame image is solid magenta.
    @MainActor
    private func upload(style: String, grade: CardGrade = .common, gifOnly: Bool = false) async throws -> CGImage {
        let pack = try #require(CardPack.bundled)
        let transport = FakeFriendsTransport { request, _ in request.httpMethod == "PATCH" ? (204, "") : (200, "{}") }
        let api = FriendsClient(
            config: FriendsConfig(baseURL: URL(string: "https://x.supabase.co")!, key: "anon"),
            transport: transport,
            storage: MemorySessionStorage(FriendsSession(
                accessToken: "t", refreshToken: "r", expiresAt: Date().addingTimeInterval(3000), userID: "U1"
            ))
        )
        let store = CardStore(service: { api }, me: { "u1" })
        var card = Self.card(grade, style: style)
        card.effects = []
        card.artPath = "u1/\(UUID().uuidString.lowercased()).jpg"
        card.framePath = "\(UUID().uuidString.lowercased()).png"
        card.frameAnimPath = "\(UUID().uuidString.lowercased()).gif"
        if gifOnly {
            // No PNG: the upload draws the GIF's frame 0 (a magenta frame, then a black one).
            card.framePath = nil
            try await store.images.store(
                ShioriCardAnimTests.gif(colors: [UIColor(red: 1, green: 0, blue: 1, alpha: 1), .black]),
                bucket: CardBucket.frames,
                path: #require(card.frameAnimationPath)
            )
        } else if let path = card.frameAnimationPath {
            // An animated edit still uploads its static PNG.
            await store.images.store(
                ShioriCardAnimTests.gif(colors: [.black, .black]),
                bucket: CardBucket.frames,
                path: path
            )
        }
        await store.images.store(
            Self.solid(.systemTeal, CGSize(width: 143, height: 203)),
            bucket: CardBucket.art,
            path: card.artPath
        )
        if let path = card.framePath {
            await store.images.store(Self.solid(UIColor(red: 1, green: 0, blue: 1, alpha: 1), CGSize(
                width: 150,
                height: 210
            )), bucket: CardBucket.frames, path: path)
        }
        #expect(await store.uploadRender(card, pack: pack))
        let png = try #require(transport.requests.first?.httpBody)
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    @MainActor
    @Test func renderUploadUsesTheEditPlan() async throws {
        let scale = 1080.0 / 1500
        func at(_ x: Double, _ y: Double) -> (Int, Int) {
            (Int(x * scale), Int(y * scale))
        }
        let edit = try await upload(style: "edit")
        #expect(edit.width == 1080 && edit.height == 1512)
        // The name banner is the image itself: no scrim, no text.
        let (bannerX, bannerY) = at(1100, 1960)
        let banner = Self.pixel(edit, x: bannerX, y: bannerY)
        #expect(banner[0] > 240 && banner[1] < 20 && banner[2] > 240)
        // Nothing drawn over the image: no gem, no serial chip.
        for (x, y) in [at(1372, 128), at(1430, 2030)] {
            let pixel = Self.pixel(edit, x: x, y: y)
            #expect(pixel[0] > 240 && pixel[1] < 20 && pixel[2] > 240)
        }
        // GIF only: its frame 0 is the still.
        let gifOnly = try await upload(style: "edit", gifOnly: true)
        let first = Self.pixel(gifOnly, x: bannerX, y: bannerY)
        #expect(first[0] > 240 && first[1] < 20 && first[2] > 240)

        // Epic AI cards get a faint holo over the image, Legendary the full holo and foil.
        let epic = try await upload(style: "edit", grade: .epic)
        let legendary = try await upload(style: "edit", grade: .legendary)
        // The screen/overlay passes change the pure magenta somewhere across the card.
        let grid = stride(from: 120.0, through: 1380, by: 140).flatMap { x in
            stride(from: 120.0, through: 1980, by: 140).map { y in at(x, y) }
        }
        func shift(_ image: CGImage) -> Int {
            grid.reduce(0) { sum, point in
                let rgb = Self.pixel(image, x: point.0, y: point.1)
                return sum + (255 - Int(rgb[0])) + Int(rgb[1]) + (255 - Int(rgb[2]))
            }
        }
        #expect(shift(epic) > 0)
        #expect(shift(legendary) > shift(epic))
        // Common and Rare (no passes) stay pure magenta at the same points.
        let rare = try await upload(style: "edit", grade: .rare)
        for image in [edit, rare] {
            #expect(grid.allSatisfy { x, y in
                let rgb = Self.pixel(image, x: x, y: y)
                return rgb[0] > 240 && rgb[1] < 20 && rgb[2] > 240
            })
        }

        let border = try await upload(style: "border")
        let scrimmed = Self.pixel(border, x: bannerX, y: bannerY)
        #expect(scrimmed[0] < 200) // the banner scrim is drawn over a border frame
    }
}
