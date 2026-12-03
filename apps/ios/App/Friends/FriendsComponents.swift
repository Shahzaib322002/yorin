import SwiftUI
import UIKit

/// A player's picture, or their initial on a colour of their own when they have none.
struct FriendsAvatar: View {
    let name: String
    let url: String?
    var size: CGFloat = 40
    var color: Color = .accentColor
    var ring: Color?

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(
                colors: [color.opacity(0.95), color.opacity(0.6)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            if let ring {
                Circle().strokeBorder(ring, lineWidth: max(2, size / 18))
            }
        }
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url, !url.isEmpty else {
                image = nil
                return
            }
            image = try? await ImageLoader.shared.image(for: url, referer: nil)
        }
    }
}

/// Colours that tell players apart in bars and charts: you in the theme colour, rivals in a
/// fixed order by ID so they keep their colour between screens.
enum LeagueColors {
    /// The first rival is coral (#FF6B6B) on both apps; more players get the next colours.
    static let rivals: [Color] = [Color(hex: 0xFF6B6B), .teal, .purple, .green, .indigo, .pink, .brown]

    static func color(for id: String, me: String, members: [String], palette: Palette) -> Color {
        if id == me {
            return palette.primary
        }
        let others = members.filter { $0 != me }.sorted()
        let index = others.firstIndex(of: id) ?? others.count
        return rivals[index % rivals.count]
    }
}

extension LeagueSnapshot {
    var memberIDs: [String] {
        Array(Set((board + monthBoard).map(\.userID))).sorted()
    }

    func color(for id: String, palette: Palette) -> Color {
        LeagueColors.color(for: id, me: me, members: memberIDs, palette: palette)
    }
}

/// A chosen title in a small capsule, under a name.
struct TitleChip: View {
    let title: String
    var compact = false

    var body: some View {
        Text(title)
            .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2 : 3)
            .background(Color.secondary.opacity(0.14), in: Capsule())
            .foregroundStyle(.secondary)
    }
}

/// Today / Week / Month / All time, as a capsule with a sliding highlight.
struct LeaguePeriodPicker: View {
    @Binding var selection: LeaguePeriod

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LeaguePeriod.allCases) { period in
                let selected = period == selection
                Button {
                    guard !selected else { return }
                    Haptics.play(.selection)
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { selection = period }
                } label: {
                    Text(period.title)
                        .font(.subheadline.weight(selected ? .bold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? palette.onPrimary : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                Capsule().fill(palette.primary.gradient)
                                    .matchedGeometryEffect(id: "highlight", in: highlight)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(4)
        .background(palette.card(dark: colorScheme == .dark), in: Capsule())
    }
}

/// Falling confetti for a moment or two. Nothing when Reduce Motion is on.
struct ConfettiView: View {
    let trigger: UUID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    private static let duration: TimeInterval = 2.6
    private static let colors: [Color] = [.yellow, .orange, .pink, .mint, .blue, .purple, .red]

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { context in
            Canvas { canvas, size in
                guard let start else { return }
                let elapsed = context.date.timeIntervalSince(start)
                guard elapsed < Self.duration else { return }
                for index in 0 ..< 90 {
                    let seed = Double(index)
                    let x = (sin(seed * 12.9898) * 0.5 + 0.5) * size.width
                    let speed = 260 + (sin(seed * 78.233) * 0.5 + 0.5) * 320
                    let delay = (sin(seed * 3.17) * 0.5 + 0.5) * 0.5
                    let time = max(elapsed - delay, 0)
                    guard time > 0 else { continue }
                    let y = -20 + speed * time
                    let sway = sin(time * 4 + seed) * 24
                    let rotation = Angle.radians(time * (3 + seed.truncatingRemainder(dividingBy: 5)))
                    let fade = max(0, 1 - max(elapsed - Self.duration + 0.6, 0) / 0.6)
                    var piece = canvas
                    piece.opacity = fade
                    piece.translateBy(x: x + sway, y: y)
                    piece.rotate(by: rotation)
                    let rect = CGRect(x: -4, y: -2.5, width: 8, height: 5)
                    piece.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(Self.colors[index % 7]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, new in
            guard new != nil, !reduceMotion else { return }
            start = Date()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.duration))
                start = nil
            }
        }
    }
}

/// A rounded card with a header, the league's building block.
struct LeagueCard<Content: View>: View {
    let title: String
    let systemImage: String
    var trailing: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ArenaSectionTitle(title, systemImage: systemImage, trailing: trailing)
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .themedCard(padding: 14, cornerRadius: 18)
        }
    }
}

/// Picture processing for avatars: square, centred, at most 512 px, JPEG.
enum AvatarImage {
    static let maxSide: CGFloat = 512

    static func jpeg(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return jpeg(from: image)
    }

    static func jpeg(from image: UIImage) -> Data? {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let side = min(pixels.width, pixels.height)
        guard side > 0 else { return nil }
        let target = min(side, maxSide)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: target, height: target), format: format)
        let scale = target / side
        let drawn = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        let squared = renderer.image { _ in
            image.draw(in: CGRect(
                x: (target - drawn.width) / 2,
                y: (target - drawn.height) / 2,
                width: drawn.width,
                height: drawn.height
            ))
        }
        return squared.jpegData(compressionQuality: 0.85)
    }
}
