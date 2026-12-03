import CoreGraphics
import Foundation
import Testing
@testable import Tachiyomi

/// Shiori Cards: the manifest, layout maths, layer order, display mapping and album rules.
struct ShioriCardsTests {
    static let manifestJSON = """
    {
      "version": 1,
      "style": "modern-fullart",
      "canvas": { "width": 1500, "height": 2100, "cornerRadius": 60 },
      "regions": {
        "art":    { "x": 36, "y": 36, "w": 1428, "h": 2028, "cornerRadius": 40 },
        "badge":  { "cx": 1372, "cy": 128, "size": 150 },
        "emblem": { "cx": 120, "cy": 120, "size": 96 },
        "banner": { "x": 36, "y": 1790, "w": 1428, "h": 274 }
      },
      "fonts": {},
      "grades": {
        "C": {
          "base": "base/C.png", "frame": "frames/C.png", "badge": "badges/C.png", "glow": "back/glow_C.png",
          "accent": "#9CA3AF",
          "text": { "name": "#FFFFFF", "body": "#E5E7EB", "muted": "#9CA3AF" },
          "bannerScrim": { "color": "#0F0E17", "opacity": 0.7 },
          "wordmark": "brand/wordmark.png", "wordmarkTint": "#D1D5DB"
        }
      },
      "themes": {
        "action": {
          "ornament": "themes/action/ornament.png", "emblem": "themes/action/emblem.png",
          "accent": "#F97316", "preferredEffects": ["ember_particles", "speed_lines"]
        }
      },
      "effects": {
        "holo_rainbow": { "file": "effects/holo_rainbow.png", "tile": true, "layer": "over",
                          "blend": "screen", "opacity": 0.45, "animation": "tilt" },
        "foil_noise": { "file": "effects/foil_noise.png", "tile": true, "layer": "frame",
                        "blend": "overlay", "opacity": 0.4, "animation": "tilt" },
        "ink_splash": { "file": "effects/ink_splash.png", "tile": false, "layer": "under",
                        "blend": "multiply", "opacity": 0.8, "animation": "none" },
        "ember_particles": { "file": "effects/ember_particles.png", "tile": false, "layer": "art",
                             "blend": "screen", "opacity": 0.9, "animation": "rise", "frames": [] },
        "aura_glow": { "file": "effects/aura_glow.png", "tile": false, "layer": "over", "blend": "add",
                       "opacity": 0.8, "animation": "pulse", "tintWithAccent": true }
      },
      "back": "back/card_back.png",
      "masks": { "art": "masks/art_window.png", "card": "masks/card_shape.png" }
    }
    """

    static func manifest() throws -> CardManifest {
        try JSONDecoder().decode(CardManifest.self, from: Data(manifestJSON.utf8))
    }

    static func card(
        _ id: String,
        grade: CardGrade = .rare,
        theme: CardTheme = .action,
        owner: String = "u1",
        series: String = "One Piece",
        serial: Int = 1,
        minutesAgo: Double = 0
    ) -> ShioriCard {
        ShioriCard(
            id: id, owner: owner, serial: serial, gradeCode: grade.rawValue, themeCode: theme.rawValue,
            effects: [], cardName: "Name \(id)", flavor: "Flavor", stats: CardStats(power: 50, aura: 40, drama: 30),
            accentHex: "#F97316", scores: nil, seriesKey: "key-\(series)", seriesTitle: series, sourceName: "MangaDex",
            chapterName: "Chapter 41", chapterNumber: 41, genres: ["Action"], artPath: "u1/a.jpg",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60), season: 1, favorite: false,
            frameStatusCode: nil, framePath: nil
        )
    }

    // MARK: Manifest

    @Test func manifestDecodesRegionsGradesThemesAndEffects() throws {
        let manifest = try Self.manifest()
        #expect(manifest.canvas.size == CGSize(width: 1500, height: 2100))
        #expect(manifest.style == "modern-fullart")
        #expect(manifest.regions.art.cgRect == CGRect(x: 36, y: 36, width: 1428, height: 2028))
        #expect(manifest.regions.art.cornerRadius == 40)
        #expect(manifest.regions.badge.cgRect == CGRect(x: 1297, y: 53, width: 150, height: 150))
        #expect(manifest.regions.emblem.cgRect == CGRect(x: 72, y: 72, width: 96, height: 96))
        #expect(manifest.regions.banner.cgRect.maxY == 2064)
        #expect(manifest.fonts?.name == nil)
        #expect(manifest.grade(.common)?.bannerScrim?.opacity == 0.7)
        #expect(CardManifest.Scrim.standard.opacity == 0.78)
        #expect(manifest.effects["foil_noise"]?.layer == .frame)
        #expect(manifest.effects["aura_glow"]?.blend == .add)
        #expect(manifest.effects["aura_glow"]?.tintWithAccent == true)
        #expect(manifest.effects["ember_particles"]?.animation == .rise)
        // Unknown themes fall back to neutral (absent here → nil).
        #expect(manifest.theme(.romance) == nil)
        #expect(manifest.theme(.action)?.accent == "#F97316")
    }

    @Test func bundledPackCoversEveryGradeThemeAndEffect() throws {
        let pack = try #require(CardPack.bundled)
        for grade in CardGrade.allCases {
            #expect(pack.manifest.grade(grade) != nil, "grade \(grade.rawValue)")
        }
        for theme in CardTheme.allCases {
            #expect(pack.manifest.themes[theme.rawValue] != nil, "theme \(theme.rawValue)")
        }
        #expect(pack.manifest.effects.count == 16)
        #expect(pack.manifest.regions.art.cgRect == CGRect(x: 36, y: 36, width: 1428, height: 2028))
        let base = try #require(pack.image(pack.manifest.grade(.common)?.base))
        #expect(base.width == 1500 && base.height == 2100)
    }

    // MARK: Layout

    @Test func regionsScaleUniformly() {
        let scale = CardGeometry.scale(
            canvas: CGSize(width: 1500, height: 2100),
            fitting: CGSize(width: 300, height: 1000)
        )
        #expect(scale == 0.2)
        #expect(CardGeometry.scaled(CGRect(x: 36, y: 36, width: 1428, height: 2028), by: scale)
            == CGRect(x: 7.2, y: 7.2, width: 285.6, height: 405.6))
    }

    @Test func coverFitFillsTheRectCentred() {
        // A wide image into the 10:11 window: height fits, sides are cut.
        let rect = CardGeometry.coverFit(
            CGSize(width: 2000, height: 1000),
            into: CGRect(x: 100, y: 210, width: 1300, height: 1430)
        )
        #expect(rect.height == 1430)
        #expect(rect.width == 2860)
        #expect(rect.midX == 750)
        #expect(rect.midY == 925)
        // A tall image: width fits.
        let tall = CardGeometry.coverFit(
            CGSize(width: 1000, height: 3000),
            into: CGRect(x: 0, y: 0, width: 1500, height: 2100)
        )
        #expect(tall.width == 1500 && tall.height == 4500 && tall.minY == -1200)
    }

    @Test func cropFrameHasTheArtWindowsShapeAndCropsFollowPanAndZoom() {
        let frame = CardCrop.frame(in: CGSize(width: 400, height: 800), inset: 20)
        #expect(abs(frame.width / frame.height - 1428.0 / 2028.0) < 0.0001)
        #expect(frame.width == 360)
        let image = CGSize(width: 1000, height: 3000)
        let size = CGSize(width: 100, height: 110)
        // Zoom 1, centred: the full width, the middle 1100 px (for a 100 × 110 frame).
        let centred = CardCrop.cropRect(image: image, frame: size, zoom: 1, offset: .zero)
        #expect(centred == CGRect(x: 0, y: 950, width: 1000, height: 1100))
        // Dragging down shows the top; too far is clamped to the edge.
        let top = CardCrop.cropRect(image: image, frame: size, zoom: 1, offset: CGSize(width: 0, height: 10000))
        #expect(top.minY == 0)
        // Zoom 2 halves the crop.
        let zoomed = CardCrop.cropRect(image: image, frame: size, zoom: 2, offset: .zero)
        #expect(zoomed.width == 500 && zoomed.height == 550)
        #expect(CardCrop.outputSize(for: CGSize(width: 2856, height: 4056)) == CGSize(width: 1428, height: 2028))
        #expect(CardCrop.outputSize(for: CGSize(width: 500, height: 710)) == CGSize(width: 500, height: 710))
    }

    @Test func textLayoutShrinksNamesToFit() {
        let available = CardTextLayout.right - CardTextLayout.left
        #expect(available == 1316)
        #expect(CardTextLayout.fittingSize(start: 64, minimum: 44, available: available) { $0 * 22 } == 58)
        #expect(CardTextLayout.fittingSize(start: 64, minimum: 44, available: 10) { $0 * 20 } == 44)
        let wordmark = CardTextLayout.wordmarkRect(imageSize: CGSize(width: 520, height: 70), canvasWidth: 1500)
        #expect(wordmark.midX == 750 && wordmark.height == 28)
        // The banner's three baselines sit inside it, top to bottom.
        #expect([CardTextLayout.nameBaseline, CardTextLayout.seriesBaseline, CardTextLayout.footerBaseline] == [
            1856,
            1912,
            2035,
        ])
        // v1.2: the name and series lines end above the card number's exclusion zone.
        #expect(CardTextLayout.seriesBaseline + 0.3 * CardTextLayout.seriesSize < CardSpec.cardIdExclusion.minY)
    }

    // MARK: Compositing order

    @Test func layersFollowTheSpecOrder() throws {
        let manifest = try Self.manifest()
        let layers = CardLayerPlan.layers(
            effects: ["aura_glow", "ember_particles", "ink_splash", "unknown", "holo_rainbow", "foil_noise"],
            manifest: manifest
        )
        #expect(layers == [
            .base, .art, .effect("ink_splash"), .effect("ember_particles"),
            .frame, .ornament, .emblem, .badge, .scrim, .text, .wordmark,
            .effect("aura_glow"), .effect("holo_rainbow"), .effect("foil_noise"),
        ])
        #expect(CardLayerPlan.clip(for: .art) == .art)
        #expect(CardLayerPlan.clip(for: .frame) == .frameOnly)
        #expect(CardLayerPlan.clip(for: .over) == .card)
        #expect(CardLayerPlan.isBelowFrame(.effect("ember_particles"), manifest: manifest))
        #expect(!CardLayerPlan.isBelowFrame(.effect("aura_glow"), manifest: manifest))
    }

    @Test func customFramesReplaceTheBodyButKeepBadgeEmblemTextAndEffects() throws {
        let manifest = try Self.manifest()
        let layers = CardLayerPlan.layers(
            effects: ["ember_particles", "holo_rainbow", "foil_noise"],
            manifest: manifest,
            customFrame: true
        )
        #expect(layers == [
            .customFrame, .emblem, .badge, .scrim, .text, .wordmark,
            .effect("holo_rainbow"), .effect("foil_noise"),
        ])
    }

    @Test func blendModesMapToCoreGraphics() {
        #expect(CardRenderer.blendMode(.screen) == .screen)
        #expect(CardRenderer.blendMode(.multiply) == .multiply)
        #expect(CardRenderer.blendMode(.overlay) == .overlay)
        #expect(CardRenderer.blendMode(.softLight) == .softLight)
        #expect(CardRenderer.blendMode(.add) == .plusLighter)
        #expect(CardRenderer.blendMode(.normal) == .normal)
    }

    @Test func tiledTexturesWrapWithTheTilt() {
        let tile = CGSize(width: 1024, height: 1024)
        #expect(CardRenderer.tileOrigin(tilt: .zero, travel: 600, tile: tile) == .zero)
        #expect(CardRenderer.tileOrigin(tilt: CGPoint(x: 1, y: 0), travel: 600, tile: tile).x == -424)
        #expect(CardRenderer.tileOrigin(tilt: CGPoint(x: -1, y: 0), travel: 600, tile: tile).x == -600)
        #expect(abs(CardRenderer.exportTilt.x - 2.0 / 3.0) < 0.000_001)
    }

    @Test func animationsMoveAndRest() {
        #expect(CardMotion.pose(.none, opacity: 0.8, time: 3, tilt: .zero) == CardEffectPose(opacity: 0.8))
        let rise = CardMotion.pose(.rise, opacity: 1, time: 10, tilt: .zero)
        #expect(rise.offset.height == -600 && rise.wrap == 2100)
        let fall = CardMotion.pose(.fall, opacity: 1, time: 10, tilt: .zero)
        #expect(fall.offset.height == 500 && fall.wrap == -2100)
        let tilt = CardMotion.pose(.tilt, opacity: 0.45, time: 0, tilt: CGPoint(x: 0.5, y: -1))
        #expect(tilt.offset == CGSize(width: 300, height: -600))
        for time in stride(from: 0.0, to: 5, by: 0.37) {
            let flicker = CardMotion.pose(.flicker, opacity: 1, time: time, tilt: .zero).opacity
            #expect(flicker >= 0.3 && flicker <= 1)
        }
        #expect(CardTilt.tilt(roll: .pi / 2, pitch: -.pi / 8) == CGPoint(x: 1, y: -0.5))
        #expect(CardTilt.tilt(drag: CGSize(width: 50, height: -400), in: CGSize(width: 200, height: 280)) == CGPoint(
            x: 0.5,
            y: -1
        ))
    }

    // MARK: Display mapping

    @Test func gradesShowTheirRanksAndFeedLines() {
        #expect(CardGrade.allCases.map(\.rank) == ["E", "D", "C", "B", "A", "S", "SR"])
        #expect(CardGrade.epic.label == "Rank B")
        #expect(!CardGrade.uncommon.isFeedWorthy && CardGrade.rare.isFeedWorthy)
        #expect(CardGrade.legendary.celebrates && !CardGrade.epic.celebrates)
        var card = Self.card("a", grade: .epic)
        card.cardName = "The Crimson Swordsman"
        #expect(CardAlbum.feedText(name: "Riku", card: card) == "Riku pulled Rank B · The Crimson Swordsman")
        card.serial = 42
        #expect(card.serialText == "No. 0042")
        #expect(card.seriesLine == "One Piece · Ch. 41")
        // 1_800_000_000 is January 2027.
        #expect(card.seasonText(zone: TimeZone(identifier: "Europe/Belgrade") ?? .gmt) == "S1·2027")
        #expect(CardTheme(rawValue: "martial_arts") == .martialArts)
        #expect(Self.card("x", theme: .neutral).theme == .neutral)
        var unknown = Self.card("y")
        unknown.gradeCode = "Z"
        #expect(unknown.grade == .common)
    }

    @Test func frameStatusesOnlyMoveForward() {
        #expect(CardFrameStatus.initial(for: .uncommon) == .none)
        #expect(CardFrameStatus.initial(for: .rare) == .pending)
        #expect(CardFrameStatus.pending.canMove(to: .ready))
        #expect(CardFrameStatus.pending.canMove(to: .failed))
        #expect(!CardFrameStatus.ready.canMove(to: .pending))
        #expect(!CardFrameStatus.failed.canMove(to: .ready))
        var card = Self.card("f")
        card.frameStatusCode = "pending"
        card.framePath = "f.png"
        #expect(card.customFramePath == nil)
        card.frameStatusCode = "ready"
        #expect(card.customFramePath == "f.png")
    }

    @Test func hexColoursParse() {
        let rgba = CardColor.rgba("#FF8000")
        #expect(rgba == [1, 128.0 / 255, 0, 1])
        #expect(CardColor.rgba("FF8000") == nil)
        #expect(CardColor.rgba("#12") == nil)
    }

    // MARK: Album

    @Test func albumFiltersAndSorts() {
        let cards = [
            Self.card("a", grade: .common, theme: .romance, owner: "u1", series: "Zeta", serial: 3, minutesAgo: 1),
            Self.card("b", grade: .mythic, theme: .action, owner: "u2", series: "alpha", serial: 1, minutesAgo: 30),
            Self.card("c", grade: .rare, theme: .action, owner: "u1", series: "Beta", serial: 2, minutesAgo: 10),
            Self.card("d", grade: .mythic, theme: .horror, owner: "u1", series: "Beta", serial: 4, minutesAgo: 5),
        ]
        let none = CardAlbumFilter()
        #expect(CardAlbum.apply(cards, filter: none, sort: .newest).map(\.id) == ["d", "a", "c", "b"])
        #expect(CardAlbum.apply(cards, filter: none, sort: .grade).map(\.id) == ["d", "b", "c", "a"])
        #expect(CardAlbum.apply(cards, filter: none, sort: .series).map(\.id) == ["b", "d", "c", "a"])
        #expect(CardAlbum.apply(cards, filter: none, sort: .oldest).map(\.id) == ["b", "c", "a", "d"])
        var filter = CardAlbumFilter()
        filter.grades = [.mythic]
        #expect(CardAlbum.apply(cards, filter: filter, sort: .newest).map(\.id) == ["d", "b"])
        filter.owner = "u1"
        #expect(CardAlbum.apply(cards, filter: filter, sort: .newest).map(\.id) == ["d"])
        filter = CardAlbumFilter(themes: [.action], series: "key-Beta")
        #expect(CardAlbum.apply(cards, filter: filter, sort: .newest).map(\.id) == ["c"])
        #expect(CardAlbum.series(in: cards).map(\.title) == ["alpha", "Beta", "Zeta"])
        #expect(CardAlbum.counts(cards).first { $0.grade == .mythic }?.count == 2)
        #expect(CardAlbum.rarest(cards)?.id == "b")
    }

    @Test func feedMergesReadsWithRarePullsByTime() {
        let read = FeedRow(
            userID: "u1",
            readAt: Date(timeIntervalSince1970: 1_800_000_000 - 120),
            seriesTitle: "One Piece"
        )
        let pulls = [
            Self.card("rare", grade: .rare, minutesAgo: 1),
            Self.card("common", grade: .common, minutesAgo: 0),
            Self.card("old", grade: .epic, minutesAgo: 60),
        ]
        let items = CardAlbum.merged(reads: [read], pulls: pulls, limit: 2)
        #expect(items == [.pull(pulls[0]), .read(read)])
    }

    @Test func arenaDayUsesTheArenaZone() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Belgrade"))
        let late = try #require(ISO8601DateFormatter().date(from: "2026-11-12T23:30:00Z"))
        #expect(CardAlbum.day(late, zone: zone) == "2026-11-13")
    }

    @Test func aPendingFrameCountsAsStuckAfterFiveMinutes() {
        let pulled = Date(timeIntervalSince1970: 1_000_000)
        #expect(!CardStore.frameLooksStuck(createdAt: pulled, now: pulled.addingTimeInterval(60)))
        #expect(!CardStore.frameLooksStuck(createdAt: pulled, now: pulled.addingTimeInterval(300)))
        #expect(CardStore.frameLooksStuck(createdAt: pulled, now: pulled.addingTimeInterval(301)))
    }
}
