#if DEBUG
    import UIKit

    /// Made-up cards for the demo (`-friends-demo`): procedural panels, every grade, two
    /// owners, one with a custom frame and two AI card edits (E and S). `-cards-open album|card`
    /// opens the album or the featured card; `-cards-open demo-card-1` opens the S edit.
    enum DemoCards {
        static let featuredID = "demo-card-L"
        /// The cards drawn as AI card edits (frame_style "edit"): the S and the E.
        static let editIndices: Set = [1, 3]
        /// The S edit is animated: `frame_path` and `frame_anim` both name its GIF (stills use frame 0).
        static let animatedIndex = 1

        private struct Spec {
            let grade: CardGrade
            let theme: CardTheme
            let name: String
            let series: String
            let flavor: String

            init(_ grade: CardGrade, _ theme: CardTheme, _ name: String, _ series: String, _ flavor: String) {
                self.grade = grade
                self.theme = theme
                self.name = name
                self.series = series
                self.flavor = flavor
            }
        }

        private static let specs: [Spec] = [
            Spec(
                .legendary,
                .action,
                "The Crimson Swordsman",
                "Solo Leveling",
                "One blade, one breath, one hundred shadows kneel."
            ),
            Spec(
                .secret,
                .fantasy,
                "Starlit Archmage",
                "Frieren",
                "A thousand years of spells, and still she smiles at flowers."
            ),
            Spec(
                .mythic,
                .martialArts,
                "Heavenly Demon",
                "Return of the Mount Hua Sect",
                "The plum blossoms fall, and so do his foes."
            ),
            Spec(.epic, .romance, "Moonlit Confession", "Kaguya-sama", "Love is war, and tonight someone surrenders."),
            Spec(.rare, .scifi, "Chainsaw Devil", "Chainsaw Man", "Rev the engine. Ask questions never."),
            Spec(.uncommon, .comedy, "Alien Grandma Chase", "Dandadan", "Turbo Granny never loses a race."),
            Spec(.common, .sports, "Striker's Ego", "Blue Lock", "The field belongs to whoever wants it most."),
            Spec(.rare, .mystery, "The Quiet Detective", "Moriarty", "Every lie leaves a footprint."),
            Spec(.epic, .isekai, "System Overlord", "Omniscient Reader", "The scenario has changed. Please choose."),
            Spec(.common, .sliceOfLife, "Rainy Café Window", "Yotsuba&!", "Today's adventure: puddles."),
        ]

        /// `-cards-many <n>` grows the set to n cards (cycling the specs) like a real league's
        /// album: mostly legacy 2:3 AI card edits, some pending or failed frames, two owners.
        static var count: Int {
            max(specs.count, UserDefaults.standard.integer(forKey: "cards-many"))
        }

        /// Beyond the first ten, two in three are still AI card edits.
        static func isEdit(_ index: Int) -> Bool {
            index < specs.count ? editIndices.contains(index) : index % 3 != 0
        }

        static func cards(me: String, rival: String) -> [ShioriCard] {
            (0 ..< count).map { index in
                let spec = specs[index % specs.count]
                let (grade, theme, name, series, flavor) = (spec.grade, spec.theme, spec.name, spec.series, spec.flavor)
                let base = 40 + grade.tier * 25
                let id = index == 0 ? featuredID : "demo-card-\(index)"
                let status = frameStatus(index, grade)
                return ShioriCard(
                    id: id,
                    owner: index.isMultiple(of: 3) ? rival : me,
                    serial: index < specs.count ? 42 - index * 3 : 100 + index,
                    gradeCode: grade.rawValue,
                    themeCode: theme.rawValue,
                    effects: effects(grade, theme),
                    cardName: name,
                    flavor: flavor,
                    stats: CardStats(power: min(base + 18, 99), aura: min(base + 9, 99), drama: min(base, 99)),
                    accentHex: CardPack.bundled?.manifest.theme(theme)?.accent,
                    scores: CardScores(composition: 6.5, emotion: 7, action: 8, iconic: 7.5, artQuality: 8),
                    seriesKey: FriendsHash.key(series),
                    seriesTitle: series,
                    sourceName: "MangaDex",
                    chapterName: "Chapter \(41 + index * 7)",
                    chapterNumber: Double(41 + index * 7),
                    genres: [theme.name],
                    artPath: "demo/\(index).jpg",
                    createdAt: Date().addingTimeInterval(-Double(index) * 7200 - 300),
                    season: 1,
                    favorite: index == 1,
                    frameStatusCode: status,
                    framePath: status == "ready" ? "\(id).\(index == animatedIndex ? "gif" : "png")" : nil,
                    frameStyleCode: isEdit(index) ? "edit" : (index == 0 ? "border" : nil),
                    frameAnimPath: index == animatedIndex ? "\(id).gif" : nil
                )
            }
        }

        private static func frameStatus(_ index: Int, _ grade: CardGrade) -> String {
            if index >= specs.count, index % 7 == 5 {
                return "pending"
            }
            if index == 0 || isEdit(index) {
                return "ready"
            }
            return grade >= .rare ? "failed" : "none"
        }

        private static func effects(_ grade: CardGrade, _ theme: CardTheme) -> [String] {
            let preferred = CardPack.bundled?.manifest.theme(theme)?.preferredEffects ?? ["sparkle_burst"]
            let count = [0, 1, 1, 2, 2, 3, 3][grade.tier]
            var list = Array(preferred.prefix(count))
            if grade >= .epic {
                list.append("foil_noise")
            }
            if grade >= .legendary {
                list.insert("holo_rainbow", at: list.count - 1)
            }
            return list
        }

        /// A dramatic made-up panel: a sky gradient, a sun and a figure's silhouette.
        static func art(_ index: Int) -> Data? {
            let size = CGSize(width: 1000, height: 1420)
            let hues: [CGFloat] = [0.02, 0.7, 0.45, 0.9, 0.55, 0.15, 0.3, 0.62, 0.58, 0.1]
            let hue = hues[index % hues.count]
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let ctx = context.cgContext
                let colors = [
                    UIColor(hue: hue, saturation: 0.75, brightness: 0.95, alpha: 1).cgColor,
                    UIColor(hue: hue + 0.08, saturation: 0.9, brightness: 0.35, alpha: 1).cgColor,
                    UIColor(hue: hue + 0.12, saturation: 0.6, brightness: 0.08, alpha: 1).cgColor,
                ]
                if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.6, 1]) {
                    ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
                }
                // The scene was drawn for 1000 × 1100; the art window is taller (1428:2028).
                ctx.translateBy(x: 0, y: 320)
                ctx.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
                ctx.fillEllipse(in: CGRect(x: 560, y: 180, width: 260, height: 260))
                ctx.setFillColor(UIColor(white: 0.02, alpha: 1).cgColor)
                ctx.fillEllipse(in: CGRect(x: 395, y: 420, width: 150, height: 170))
                let body = UIBezierPath()
                body.move(to: CGPoint(x: 260, y: 1100))
                body.addCurve(
                    to: CGPoint(x: 470, y: 560),
                    controlPoint1: CGPoint(x: 300, y: 800),
                    controlPoint2: CGPoint(x: 360, y: 600)
                )
                body.addCurve(
                    to: CGPoint(x: 720, y: 1100),
                    controlPoint1: CGPoint(x: 600, y: 600),
                    controlPoint2: CGPoint(x: 660, y: 820)
                )
                body.close()
                ctx.addPath(body.cgPath)
                ctx.fillPath()
                ctx.setStrokeColor(UIColor(white: 0.95, alpha: 0.9).cgColor)
                ctx.setLineWidth(10)
                ctx.move(to: CGPoint(x: 560, y: 640))
                ctx.addLine(to: CGPoint(x: 900, y: 260))
                ctx.strokePath()
            }
            return image.jpegData(compressionQuality: 0.85)
        }

        /// A thin line inside the edge and gold rings at the art window's corners.
        private static func flourishes(_ ctx: CGContext, card: CGRect) {
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.7).cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(card.insetBy(dx: 14, dy: 14))
            ctx.setStrokeColor(UIColor(red: 1, green: 0.85, blue: 0.45, alpha: 0.9).cgColor)
            ctx.setLineWidth(8)
            let corners = [
                CGPoint(x: 36, y: 36), CGPoint(x: card.maxX - 36, y: 36),
                CGPoint(x: 36, y: card.maxY - 36), CGPoint(x: card.maxX - 36, y: card.maxY - 36),
            ]
            for corner in corners {
                for radius in [CGFloat(40), 60] {
                    ctx.addEllipse(in: CGRect(
                        x: corner.x - radius,
                        y: corner.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    ))
                }
            }
            ctx.strokePath()
        }

        /// A stand-in custom frame: the art in its window, a thin gold band and corner
        /// flourishes fading ~60 px into the art (CARD_SPEC §12).
        static func customFrame(art: Data?) -> Data? {
            guard let pack = CardPack.bundled else { return nil }
            let manifest = pack.manifest
            let size = manifest.canvas.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let ctx = context.cgContext
                let card = CGRect(origin: .zero, size: size)
                ctx.addPath(CardRenderer.cardPath(manifest))
                ctx.clip()
                let colors = [
                    UIColor(red: 0.98, green: 0.78, blue: 0.3, alpha: 1).cgColor,
                    UIColor(red: 0.55, green: 0.2, blue: 0.05, alpha: 1).cgColor,
                    UIColor(red: 0.98, green: 0.6, blue: 0.2, alpha: 1).cgColor,
                ]
                if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.5, 1]) {
                    ctx.drawLinearGradient(
                        gradient,
                        start: .zero,
                        end: CGPoint(x: size.width, y: size.height),
                        options: []
                    )
                }
                let window = manifest.regions.art.cgRect
                if let art, let picture = UIImage(data: art) {
                    ctx.saveGState()
                    ctx.addPath(CGPath(roundedRect: window, cornerWidth: 40, cornerHeight: 40, transform: nil))
                    ctx.clip()
                    picture.draw(in: CardGeometry.coverFit(picture.size, into: window))
                    ctx.restoreGState()
                }
                flourishes(ctx, card: card)
            }
            return image.pngData()
        }
    }

    extension DemoFriendsService: CardService {
        func uploadCardArt(jpeg _: Data) -> String {
            "me/demo-upload.jpg"
        }

        func pullCard(_ request: CardPullRequest) async throws -> CardPullResult {
            try await Task.sleep(for: .seconds(2))
            var card = DemoCards.cards(me: "me", rival: "milo")[3]
            card.id = UUID().uuidString
            card.owner = "me"
            card.serial = 77
            card.artPath = request.artPath
            card.seriesTitle = request.seriesTitle
            card.chapterNumber = request.chapterNumber
            if let name = request.cardName {
                card.cardName = name
            }
            card.scores?.artFill = request.artFill
            card.createdAt = Date()
            card.frameStatusCode = "failed"
            card.framePath = nil
            card.frameStyleCode = nil
            return .card(card, pullsToday: 3, startFrame: false)
        }

        func startCardFrame(cardID _: String) {}

        func card(id: String) -> ShioriCard? {
            DemoCards.cards(me: "me", rival: "milo").first { $0.id == id }
        }

        func cards(owner: String?, limit _: Int) -> [ShioriCard] {
            DemoCards.cards(me: "me", rival: "milo").filter { owner == nil || $0.owner == owner }
        }

        func cardFeed(limit _: Int) -> [ShioriCard] {
            DemoCards.cards(me: "me", rival: "milo").filter(\.grade.isFeedWorthy)
        }

        func setFavorite(cardID _: String, _: Bool) {}
        func deleteCard(_: ShioriCard) {}

        func cardImage(bucket: String, path: String) throws -> Data {
            let index = Int(path.split(separator: "/").last?.split(separator: ".").first ?? "") ?? 0
            let data: Data? = if bucket == CardBucket.frames {
                DemoCards.frameImage(path: path)
            } else {
                DemoCards.art(index)
            }
            guard let data else { throw FriendsError.invalidResponse }
            return data
        }

        func pullsToday(user: String, day _: String) -> Int {
            user == "me" ? 3 : 5
        }

        func uploadCardRender(cardID: String, png _: Data) -> String {
            "me/\(cardID).png"
        }
    }

    extension CardStore {
        /// The card `-cards-open card` shows.
        var debugFeatured: String? {
            DemoCards.featuredID
        }
    }
#endif
