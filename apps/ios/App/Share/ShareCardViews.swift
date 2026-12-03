import SwiftUI

/// A manga's share card, drawn on a 360 point canvas (rendered at 3× to 1080 pixels wide) in one
/// of three looks, all keyed to the theme's accent colour.
struct ShareCardView: View {
    let content: ShareCardContent
    let style: ShareCardStyle
    let format: ShareCardFormat
    let accent: Color
    var showDescription = true
    var showScore = true

    var body: some View {
        Group {
            switch style {
            case .poster: PosterCard(card: self)
            case .minimal: MinimalCard(card: self)
            case .glass: GlassCard(card: self)
            }
        }
        .frame(width: format.canvas.width, height: format.canvas.height)
        .clipped()
        .environment(\.colorScheme, style == .minimal ? .light : .dark)
    }

    var isStory: Bool {
        format == .story
    }

    var description: String? {
        guard showDescription, let text = content.description else { return nil }
        return ShareCardContent.excerpt(text, limit: format.descriptionLimit)
    }

    var score: ShareCardContent.Score? {
        showScore ? content.score : nil
    }

    var genres: [String] {
        Array(content.genres.prefix(format.maxGenres))
    }

    /// "MangaDex · English".
    var sourceLine: String {
        [content.sourceName, content.language].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var chaptersText: String {
        content.chapterCount == 1 ? "1 chapter" : "\(content.chapterCount) chapters"
    }

    /// The accent when it reads on dark backgrounds, else white (Yin, for one, is black).
    var accentOnDark: Color {
        accent.contrastRatio(with: Color(white: 0.08)) >= 3 ? accent : .white
    }

    /// The accent when it reads on the light paper, else near black (Yang is white).
    var accentOnLight: Color {
        accent.contrastRatio(with: Color(white: 0.96)) >= 3 ? accent : Color(white: 0.12)
    }
}

// MARK: Poster

/// The cover blurred edge to edge, the sharp cover in the middle and the details under it.
private struct PosterCard: View {
    let card: ShareCardView

    var body: some View {
        let content = card.content
        let tint = card.accentOnDark
        ZStack {
            CardBackdrop(image: content.cover, size: card.format.canvas, blur: 30, fallback: tint)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.2), location: 0),
                    .init(color: .black.opacity(0.45), location: 0.4),
                    .init(color: .black.opacity(0.92), location: 0.82),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(colors: [tint.opacity(0.35), .clear], center: .top, startRadius: 0, endRadius: 260)
            VStack(spacing: 0) {
                HStack {
                    BrandMark(tint: tint, size: 18)
                    Spacer()
                    CardPill(text: content.status.title, systemImage: content.status.systemImage, tint: .white)
                }
                Spacer(minLength: 10)
                CardCoverArt(image: content.cover, width: card.isStory ? 164 : 112, radius: 10, tint: tint)
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 12)
                Spacer().frame(height: card.isStory ? 26 : 16)
                Text(content.title)
                    .font(.system(size: card.isStory ? 27 : 21, weight: .heavy))
                    .tracking(-0.3)
                    .multilineTextAlignment(.center)
                    .lineLimit(card.isStory ? 3 : 2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                if let author = content.author {
                    Text(author.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(1.4)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                        .padding(.top, 5)
                }
                stats.padding(.top, 12)
                if !card.genres.isEmpty {
                    ChipFlow(spacing: 5, maxRows: card.isStory ? 2 : 1, centered: true) {
                        ForEach(card.genres, id: \.self) { CardChip(text: $0, style: .glass) }
                    }
                    .padding(.top, 10)
                }
                if card.isStory, let description = card.description {
                    Text(description)
                        .font(.system(size: 12))
                        .lineSpacing(2.5)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(5)
                        .layoutPriority(-1)
                        .padding(.top, 16)
                        .padding(.horizontal, 6)
                }
                Spacer(minLength: 12)
                CardFooter(source: card.sourceLine, tint: tint, foreground: .white)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
    }

    private var stats: some View {
        HStack(spacing: 6) {
            CardPill(text: card.chaptersText, systemImage: "books.vertical", tint: .white)
            if let latest = card.content.latestChapter {
                CardPill(text: latest, systemImage: "sparkle", tint: .white)
            }
            if let score = card.score {
                CardPill(text: score.value, systemImage: "star.fill", tint: card.accentOnDark)
            }
        }
    }
}

// MARK: Minimal

/// Editorial: warm paper, serif title, the cover beside the facts and a thin accent rule.
private struct MinimalCard: View {
    let card: ShareCardView

    private let ink = Color(white: 0.1)

    var body: some View {
        let content = card.content
        let tint = card.accentOnLight
        ZStack {
            Color(hex: 0xF7F4EE).blended(with: card.accent, ratio: 0.035)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(Brand.name.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(3)
                    Spacer()
                    Text(card.sourceLine).font(.system(size: 9.5, weight: .medium)).lineLimit(1)
                }
                .foregroundStyle(ink.opacity(0.5))
                Spacer().frame(height: 18)
                if card.isStory {
                    CardCoverArt(image: content.cover, width: 164, radius: 6, tint: tint)
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                        .frame(maxWidth: .infinity)
                    Spacer().frame(height: 22)
                    titleBlock
                    facts.padding(.top, 12)
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        CardCoverArt(image: content.cover, width: 112, radius: 6, tint: tint)
                            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                        VStack(alignment: .leading, spacing: 0) {
                            titleBlock
                            Spacer(minLength: 8)
                            facts
                        }
                        .frame(height: 168)
                    }
                }
                Capsule().fill(tint).frame(width: 28, height: 3).padding(.vertical, 16)
                if let description = card.description {
                    Text(description)
                        .font(.system(size: 12, design: .serif))
                        .lineSpacing(2.5)
                        .foregroundStyle(ink.opacity(0.78))
                        .lineLimit(card.isStory ? 5 : 4)
                        .layoutPriority(-1)
                        .padding(.bottom, 14)
                }
                if !card.genres.isEmpty {
                    ChipFlow(spacing: 5, maxRows: 2) {
                        ForEach(card.genres, id: \.self) { CardChip(text: $0, style: .outline(tint)) }
                    }
                }
                Spacer(minLength: 12)
                Rectangle().fill(ink.opacity(0.1)).frame(height: 0.5)
                HStack {
                    if let score = card.score {
                        Label("\(score.value) on \(score.tracker)", systemImage: "star.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        BrandGlyph(tint: tint, size: 16)
                        Text("Read on \(Brand.name)").font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(ink)
                .padding(.top, 10)
            }
            .foregroundStyle(ink)
            .padding(26)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(card.content.title)
                .font(.system(size: card.isStory ? 26 : 21, weight: .semibold, design: .serif))
                .lineLimit(card.isStory ? 3 : 4)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            if let author = card.content.author {
                Text(author).font(.system(size: 12, weight: .medium)).foregroundStyle(ink.opacity(0.55)).lineLimit(1)
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 5) {
            fact(card.content.status.title, systemImage: card.content.status.systemImage)
            fact(card.chaptersText, systemImage: "books.vertical")
            if let latest = card.content.latestChapter {
                fact(latest, systemImage: "sparkle")
            }
        }
    }

    private func fact(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(card.accentOnLight)
                .frame(width: 13)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(ink.opacity(0.72)).lineLimit(1)
        }
    }
}

// MARK: Dark glass

/// The blurred cover lit by an accent glow, with the details on a frosted card.
private struct GlassCard: View {
    let card: ShareCardView

    var body: some View {
        let content = card.content
        let tint = card.accentOnDark
        ZStack {
            CardBackdrop(image: content.cover, size: card.format.canvas, blur: 26, fallback: tint)
            Color.black.opacity(0.5)
            RadialGradient(colors: [tint.opacity(0.5), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 320)
            RadialGradient(colors: [.white.opacity(0.12), .clear], center: .topLeading, startRadius: 0, endRadius: 240)
            VStack(spacing: 0) {
                HStack {
                    BrandMark(tint: tint, size: 18)
                    Spacer()
                    CardPill(text: card.sourceLine, systemImage: "safari", tint: .white)
                }
                Spacer(minLength: 12)
                panel(tint: tint)
                Spacer(minLength: 12)
                HStack(spacing: 6) {
                    Text("Read on").foregroundStyle(.white.opacity(0.6))
                    Text(Brand.name).fontWeight(.bold)
                    Circle().fill(tint).frame(width: 5, height: 5)
                }
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
            }
            .foregroundStyle(.white)
            .padding(20)
        }
    }

    private func panel(tint: Color) -> some View {
        let content = card.content
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 14) {
                CardCoverArt(image: content.cover, width: card.isStory ? 124 : 92, radius: 10, tint: tint)
                    .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
                VStack(alignment: .leading, spacing: 6) {
                    CardPill(text: content.status.title, systemImage: content.status.systemImage, tint: tint)
                    Text(content.title)
                        .font(.system(size: card.isStory ? 24 : 19, weight: .bold, design: .rounded))
                        .lineLimit(3)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                    if let author = content.author {
                        Text(author).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }
            }
            HStack(spacing: 8) {
                GlassTile(value: "\(content.chapterCount)", label: "Chapters")
                if let latest = content.latestChapter {
                    GlassTile(value: latest, label: "Latest")
                }
                if let score = card.score {
                    GlassTile(value: score.value, label: score.tracker, systemImage: "star.fill", tint: tint)
                }
            }
            if !card.genres.isEmpty {
                ChipFlow(spacing: 5, maxRows: card.isStory ? 3 : 1) {
                    ForEach(card.genres, id: \.self) { CardChip(text: $0, style: .glass) }
                }
            }
            if let description = card.description {
                Text(description)
                    .font(.system(size: 11.5))
                    .lineSpacing(2)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(card.isStory ? 6 : 2)
                    .layoutPriority(-1)
            }
        }
        .padding(16)
        .background { glass }
    }

    private var glass: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(.white.opacity(0.09))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.4), .white.opacity(0.06), .white.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
    }
}

// MARK: Pieces

/// The cover filling the canvas, blurred, its soft edges kept outside the canvas.
struct CardBackdrop: View {
    let image: UIImage?
    let size: CGSize
    let blur: CGFloat
    let fallback: Color

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width + blur * 4, height: size.height + blur * 4)
                    .clipped()
                    .saturation(1.25)
                    .blur(radius: blur, opaque: true)
            } else {
                LinearGradient(colors: [fallback.opacity(0.7), .black], startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// The cover at 2:3 with a hairline edge, or an accent placeholder without one.
struct CardCoverArt: View {
    let image: UIImage?
    let width: CGFloat
    let radius: CGFloat
    let tint: Color

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [tint, tint.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "book.closed.fill").font(.system(size: width / 4))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(
                .white.opacity(0.16),
                lineWidth: 0.5
            )
        }
    }
}

/// The app's mark: the Crescent O icon. `tint` is the card's accent, kept for callers that pass it.
struct BrandGlyph: View {
    let tint: Color
    let size: CGFloat

    var body: some View {
        Image("YorinLogo")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// The mark with the app's name beside it.
struct BrandMark: View {
    let tint: Color
    let size: CGFloat

    var body: some View {
        HStack(spacing: 6) {
            BrandGlyph(tint: tint, size: size)
            Text(Brand.name).font(.system(size: size * 0.68, weight: .bold, design: .rounded))
        }
    }
}

/// A small capsule with an icon, for status and counts.
private struct CardPill: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage).font(.system(size: 8.5, weight: .bold)).foregroundStyle(tint)
            Text(text).font(.system(size: 10, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(.white.opacity(0.14), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
    }
}

private struct CardChip: View {
    enum Style {
        case glass
        case outline(Color)
    }

    let text: String
    let style: Style

    var body: some View {
        switch style {
        case .glass:
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.white.opacity(0.1), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
        case let .outline(tint):
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint.opacity(0.07), in: Capsule())
                .overlay { Capsule().strokeBorder(tint.opacity(0.45), lineWidth: 0.6) }
        }
    }
}

private struct GlassTile: View {
    let value: String
    let label: String
    var systemImage: String?
    var tint: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
                }
                Text(value).font(.system(size: 13.5, weight: .bold, design: .rounded)).lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Text(label.uppercased())
                .font(.system(size: 8, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The poster's bottom line: where it is from, and where to read it.
private struct CardFooter: View {
    let source: String
    let tint: Color
    let foreground: Color

    var body: some View {
        VStack(spacing: 10) {
            Rectangle().fill(foreground.opacity(0.16)).frame(height: 0.5)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SOURCE").font(.system(size: 7.5, weight: .bold)).tracking(1.2).opacity(0.5)
                    Text(source).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("READ ON").font(.system(size: 7.5, weight: .bold)).tracking(1.2).opacity(0.5)
                    HStack(spacing: 5) {
                        BrandGlyph(tint: tint, size: 13)
                        Text(Brand.name).font(.system(size: 11.5, weight: .bold, design: .rounded))
                    }
                }
            }
            .foregroundStyle(foreground)
        }
    }
}
