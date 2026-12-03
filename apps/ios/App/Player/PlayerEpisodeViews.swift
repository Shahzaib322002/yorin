import SwiftUI

/// The in-player episodes panel (landscape side panel, portrait sheet, iPad sidebar).
struct PlayerEpisodesPanel: View {
    let model: PlayerModel
    var closesSheet = true

    var body: some View {
        ScrollViewReader { proxy in
            LazyVStack(spacing: 8) {
                if let next = model.nextEpisode {
                    PlayerSectionHeader(title: "Up next")
                    PlayerEpisodeRow(
                        episode: next,
                        current: false,
                        artwork: model.session.artworkURL,
                        stillWidth: 132
                    ) { play(next) }
                    PlayerSectionHeader(title: "All episodes")
                }
                ForEach(model.episodes) { episode in
                    PlayerEpisodeRow(
                        episode: episode,
                        current: episode.id == model.episode.id,
                        artwork: model.session.artworkURL,
                        stillWidth: 132
                    ) { play(episode) }
                        .id(episode.id)
                }
            }
            .padding(.top, 8)
            .onAppear { proxy.scrollTo(model.episode.id, anchor: .center) }
        }
    }

    private func play(_ episode: PlayerEpisode) {
        if closesSheet {
            model.closeSheet()
        }
        Task { await model.play(episode: episode) }
    }
}

/// An episode with its 16:9 still, progress, filler badge, watched check and the current highlight.
struct PlayerEpisodeRow: View {
    let episode: PlayerEpisode
    let current: Bool
    var artwork: URL?
    var stillWidth: CGFloat = 140
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PlayerEpisodeStill(episode: episode, width: stillWidth, artwork: artwork, playing: current)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(episode.shortLabel)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(current ? palette.primary : .white.opacity(0.65))
                        if episode.filler {
                            Text("FILLER")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.orange.opacity(0.85), in: Capsule())
                        }
                        if current {
                            Text("NOW PLAYING")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(palette.primary)
                        }
                    }
                    Text(episode.title.isEmpty ? "Episode \(episode.numberLabel.dropFirst())" : episode.title)
                        .font(.subheadline.weight(current ? .semibold : .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: episode.seen ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(episode
                        .seen ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.white.opacity(0.25)))
            }
            .padding(6)
            .background(
                current ? palette.primary.opacity(0.16) : .white.opacity(0.0001),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                if current {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(palette.primary.opacity(0.5), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .opacity(episode.seen && !current ? 0.72 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityValue([episode.seen ? "Watched" : nil, current ? "Now playing" : nil]
            .compactMap(\.self).joined(separator: ", "))
    }

    /// "24m", "12m left".
    private var detail: String? {
        guard episode.durationMs > 0 else { return nil }
        if episode.positionMs > 0, !episode.seen {
            return MediaTimeText.left(episode.durationMs - episode.positionMs)
        }
        return MediaTimeText.duration(episode.durationMs)
    }
}

/// A 16:9 still with the saved progress along its bottom. Without a still it crops the show's artwork, and
/// without that it draws a tinted card with the number: never blank.
struct PlayerEpisodeStill: View {
    let episode: PlayerEpisode
    let width: CGFloat
    var artwork: URL?
    var playing = false

    @Environment(\.palette) private var palette

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            placeholder
            if let url = episode.stillURL ?? artwork {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                            .overlay {
                                if episode.stillURL == nil {
                                    // The artwork stand-in gets the number on it, so rows still differ.
                                    Color.black.opacity(0.35)
                                    Text(episode.numberLabel)
                                        .font(.system(size: width * 0.16, weight: .heavy))
                                        .foregroundStyle(.white.opacity(0.9))
                                }
                            }
                    }
                }
            }
            if playing {
                Image(systemName: "waveform")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(palette.primary, in: Circle())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if episode.durationMs > 0, episode.positionMs > 0, !episode.seen {
                GeometryReader { geometry in
                    let fraction = min(Double(episode.positionMs) / Double(episode.durationMs), 1)
                    VStack {
                        Spacer()
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.3))
                            Rectangle().fill(palette.primary).frame(width: geometry.size.width * fraction)
                        }
                        .frame(height: 3)
                    }
                }
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        let hue = Double(abs(Int(truncatingIfNeeded: episode.id &* 47)) % 360) / 360
        return LinearGradient(
            colors: [
                Color(hue: hue, saturation: 0.45, brightness: 0.42),
                Color(hue: hue, saturation: 0.5, brightness: 0.2),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Text(episode.numberLabel)
                .font(.system(size: width * 0.16, weight: .heavy))
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}
