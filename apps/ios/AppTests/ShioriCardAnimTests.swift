import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Tachiyomi

/// Animated card edits (`frame_anim`): the live view plays the GIF as the whole card;
/// exports, uploads and thumbnails draw the PNG, else the GIF's frame 0.
struct ShioriCardAnimTests {
    private static func decode(anim: String?, style: String = "edit", framePath: String? = "c1.png") throws
        -> ShioriCard {
        var extra = ""
        if let anim {
            extra += #","frame_anim":"\#(anim)""#
        }
        if let framePath {
            extra += #","frame_path":"\#(framePath)""#
        }
        let json = """
        [{"id":"c1","owner":"u1","serial":1,"grade":"S","theme":"action","effects":["holo_rainbow"],
        "card_name":"N","flavor":"F","stats":{"power":1,"aura":1,"drama":1},"series_title":"S",
        "art_path":"u1/a.jpg","created_at":"2026-11-12T10:00:00+00:00","season":1,"favorite":false,
        "frame_status":"ready","frame_style":"\(style)","frame_anim_transform":{"sx":1}\(extra)}]
        """
        return try #require(try FriendsJSON.decoder().decode([ShioriCard].self, from: Data(json.utf8)).first)
    }

    /// A GIF of solid 10 × 14 (card-shaped) frames, 80 ms each.
    static func gif(colors: [UIColor]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, colors.count, nil)
        for color in colors {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 14)).image {
                color.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 10, height: 14))
            }
            let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]]
            if let cg = image.cgImage, let destination {
                CGImageDestinationAddImage(destination, cg, delay as CFDictionary)
            }
        }
        if let destination {
            CGImageDestinationFinalize(destination)
        }
        return data as Data
    }

    // MARK: Decoding

    @Test func frameAnimDecodes() throws {
        // frame_anim_transform is gone from the contract; a stray one is ignored.
        let card = try Self.decode(anim: "card-frames/c1.gif")
        #expect(card.frameAnimPath == "card-frames/c1.gif")
        #expect(card.frameAnimationPath == "c1.gif")
        #expect(card.frameImagePath == "c1.png")
        // GIF only: stills use its frame 0.
        let gifOnly = try Self.decode(anim: "c1.gif", framePath: nil)
        #expect(gifOnly.frameImagePath == "c1.gif" && gifOnly.isCardEdit)
        // The server's shape: frame_path and frame_anim name the same GIF; a GIF frame_path alone
        // is detected too.
        let same = try Self.decode(anim: "c1.gif", framePath: "c1.gif")
        #expect(same.frameImagePath == "c1.gif" && same.frameAnimationPath == "c1.gif")
        #expect(try Self.decode(anim: nil, framePath: "c1.GIF").frameAnimationPath == "c1.GIF")
    }

    @Test func missingAnimFallsBackToTheStaticEdit() throws {
        let none = try Self.decode(anim: nil)
        #expect(none.frameAnimationPath == nil && none.isCardEdit)
        #expect(try Self.decode(anim: "").frameAnimationPath == nil)
        #expect(try Self.decode(anim: "c1.gif", style: "border").frameAnimationPath == nil)
        var pending = try Self.decode(anim: "c1.gif")
        pending.frameStatusCode = "pending"
        #expect(pending.frameAnimationPath == nil && pending.frameImagePath == nil)
    }

    @Test func gifDecodingAndFallback() {
        #expect(CardFrameAnimation.decode(Data("not a gif".utf8)) == nil)
        #expect(CardFrameAnimation.decode(Data()) == nil)
        let animation = CardFrameAnimation.decode(Self.gif(colors: [.red, .green, .blue]))
        #expect(animation?.frames.count == 3)
        #expect(abs((animation?.duration ?? 0) - 0.24) < 0.001)
        #expect(animation?.frame(at: 0) === animation?.frames[0])
        #expect(animation?.frame(at: 0.1) === animation?.frames[1])
        #expect(animation?.frame(at: 0.25) === animation?.frames[0])
    }

    // MARK: Layer plan

    @Test func animatedPlanVersusStatic() throws {
        let manifest = try ShioriCardsTests.manifest()
        let face = try CardFace(card: Self.decode(anim: "c1.gif"), zone: .gmt)
        // Playing: the GIF is the whole card, nothing over it.
        #expect(CardLayerPlan.layers(for: face, manifest: manifest, customFrame: true, animation: true) == [
            .backdrop, .animatedFrame,
        ])
        // No GIF decoded: the static edit.
        // No GIF decoded: the static edit with its effects.
        #expect(CardLayerPlan.layers(for: face, manifest: manifest, customFrame: true) == [
            .backdrop,
            .customFrame,
            .effect("holo_rainbow"),
            .effect("foil_noise"),
        ])
        #expect(CardLayerPlan.isBelowFrame(.animatedFrame, manifest: manifest))
        var border = face
        border.frameStyle = .border
        #expect(!CardLayerPlan.isAnimated(border, animation: true))
    }

    @Test func exportsStayStatic() throws {
        let manifest = try ShioriCardsTests.manifest()
        let face = try CardFace(card: Self.decode(anim: "c1.gif"), zone: .gmt)
        // The export, the upload and thumbnails pass no animation frame.
        #expect(CardRenderer.plan(face, manifest: manifest, customFrame: true, animation: false) == [
            .backdrop,
            .customFrame,
            .effect("holo_rainbow"),
            .effect("foil_noise"),
        ])
    }

    @MainActor
    @Test func thumbnailsUseFrameZeroAndOnlyLiveViewsLoadTheGIF() async throws {
        let store = CardStore(service: { nil }, me: { "u1" })
        let card = try Self.decode(anim: "card-frames/\(UUID().uuidString).gif", framePath: nil)
        let path = try #require(card.frameAnimationPath)
        await store.images.store(Self.gif(colors: [.red, .blue]), bucket: CardBucket.frames, path: path)
        let still = await store.images(for: card)
        #expect(still.animation == nil)
        #expect(still.customFrame != nil) // frame 0
        #expect(await store.images(for: card, animated: true).animation?.frames.count == 2)
    }
}
