import MediaCore
import SwiftUI

/// One line of the header: a 16 pt icon and a short fact ("2023 · TV · 28 episodes").
struct ShowFact: Hashable, Identifiable {
    let icon: String
    let text: String

    var id: String {
        icon + text
    }
}

/// The anime and TV header, laid out like the manga header: the poster (118 wide) and beside it, top-aligned with the
/// poster, the kind label, the title (up to 4 lines), one fact per line and the rating.
struct ShowHeader: View {
    let title: String
    let cover: String?
    var kindLabel: String?
    var facts: [ShowFact] = []
    let rating: (value: Double, source: String)?
    /// The other name under the title ("English titles": the original while the English one is shown).
    var subtitle: String?

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        AdaptiveStack(verticalAlignment: .top, spacing: 16) {
            MediaPoster(title: title, coverURL: cover, cornerRadius: 8)
                .frame(width: 118)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if let kindLabel {
                    Text(kindLabel)
                        .font(.caption.weight(.semibold))
                        .kerning(1.2)
                        .foregroundStyle(palette.readableAccent(on: palette.background))
                }
                Text(title)
                    .font(.title3.weight(.bold))
                    .adaptiveLineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .adaptiveLineLimit(2)
                        .textSelection(.enabled)
                }
                ForEach(facts) { fact in
                    Label(fact.text, systemImage: fact.icon)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .labelStyle(ShowFactLabelStyle())
                }
                if let rating {
                    ShowRatingLine(value: rating.value, source: rating.source)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }
}

/// `★ 9.0 AniList`: a yellow star, the score with one decimal, the source in secondary text.
struct ShowRatingLine: View {
    let value: Double
    let source: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "star.fill")
                .font(.system(size: 14))
                .foregroundStyle(.yellow)
            Text(String(format: "%.1f", value))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(source)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Rated %.1f on %@", value, source))
    }
}

/// The header's fact rows: a fixed-width icon column so the texts line up.
private struct ShowFactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.system(size: 14)).frame(width: 18)
            configuration.title
        }
    }
}

/// What the movie page adds under the manga-style header: the italic tagline and the rating pills
/// (`★ 8.0 IMDb`, `★ 7.8 TMDB`).
struct ShowMovieExtras: View {
    let tagline: String?
    let ratings: [(value: Double, source: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let tagline {
                Text(tagline)
                    .font(.subheadline.italic())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
            }
            if !ratings.isEmpty {
                HStack(spacing: 8) {
                    ForEach(ratings, id: \.source) { rating in
                        HStack(spacing: 5) {
                            Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(.yellow)
                            Text(String(format: "%.1f", rating.value))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                            Text(rating.source).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.primary.opacity(0.07), in: Capsule())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(String(format: "Rated %.1f on %@", rating.value, rating.source))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
            }
        }
    }
}

/// The movie page's Play button: full width, 54 high, corner 14, in the accent. "Resume · 52 min left" with a thin
/// progress line along its foot while started; "Play · Watched" once watched. Long press opens the stream picker.
struct ShowPlayButton: View {
    let title: String
    let progress: Double
    let play: () -> Void
    let choose: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Label(title, systemImage: "play.fill")
            .font(.headline)
            .foregroundStyle(palette.onPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(palette.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .bottom) {
                if progress > 0 {
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(palette.onPrimary.opacity(0.85))
                            .frame(width: geometry.size.width * min(1, progress), height: 3)
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onTapGesture(perform: play)
            .onLongPressGesture {
                Haptics.play(.press)
                choose()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, play)
            .accessibilityAction(named: "Choose source", choose)
            .padding(.horizontal, 16)
    }
}

/// Sub | Dub beside the play button (anime whose source has both): two segments in a glass capsule, the chosen one
/// filled with the accent.
struct ShowSubDubToggle: View {
    let selection: StreamKind
    let accent: Color
    let onAccent: Color
    let choose: (StreamKind) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment(.sub)
            segment(.dub)
        }
        .padding(3)
        .glassBackground(.regularMaterial, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sub or Dub")
    }

    private func segment(_ kind: StreamKind) -> some View {
        let selected = selection == kind
        return Button {
            guard !selected else { return }
            Haptics.play(.selection)
            choose(kind)
        } label: {
            Text(kind == .dub ? "Dub" : "Sub")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(selected ? onAccent : Color.primary)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background {
                    if selected {
                        Capsule().fill(accent)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(kind == .dub ? "show.dub" : "show.sub")
    }
}

/// A tile of the action row, as the manga page's: icon over a small caption on a rounded card; filled with the accent
/// when it's "on".
struct ShowActionTile<Icon: View>: View {
    let title: String
    let filled: Bool
    @ViewBuilder let icon: Icon

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        VStack(spacing: 3) {
            icon
                .font(.title3)
                .frame(height: 24)
                .foregroundStyle(filled ? palette.onPrimary : palette.readableAccent(on: card))
            Text(title)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(filled ? palette.onPrimary : Color.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(filled ? palette.primary : card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The genres in one scrolling row: accent text on a 12 % accent fill, as manga tags.
struct ShowGenreChips: View {
    let genres: [String]

    @Environment(\.palette) private var palette

    var body: some View {
        if !genres.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(genres, id: \.self) { genre in
                        Text(genre)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.primary.opacity(0.12), in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Genres")
            .accessibilityValue(genres.joined(separator: ", "))
        }
    }
}

/// A round 44 pt button with a quiet translucent fill.
struct ShowRoundIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(.primary.opacity(0.07), in: Circle())
            .contentShape(Circle())
    }
}

/// The primary capsule: accent filled, or translucent once it's done ("In library").
struct ShowPrimaryCapsule: View {
    let title: String
    let systemImage: String
    var filled = true
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(filled ? palette.onPrimary : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background {
                    if filled {
                        Capsule().fill(palette.primary)
                    } else {
                        Capsule().fill(.primary.opacity(0.07))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The description: three lines and "More" in the accent that expands in place.
struct ShowDescription: View {
    let text: String

    @Environment(\.palette) private var palette
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(expanded ? nil : 3)
            Button(expanded ? "Less" : "More") {
                Motion.animate { expanded.toggle() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.readableAccent(on: palette.background))
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }
}

/// A small semibold section title inside a tab.
struct ShowSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A chip: a translucent capsule with a short label.
struct ShowChip: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.primary.opacity(0.07), in: Capsule())
    }
}
