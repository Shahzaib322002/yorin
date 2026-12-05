import MediaCore
import SwiftUI

/// The in-player episodes panel (landscape side panel, portrait sheet, iPad sidebar): the season selector on top
/// (chips, or a menu past six seasons), up next, then that season's episodes in compact rows, opening on the playing
/// episode's season with its row in view.
struct PlayerEpisodesPanel: View {
    let model: PlayerModel
    var closesSheet = true

    @State private var pickedSeason: Int?

    var body: some View {
        let seasons = PlayerSeasonList(episodes: model.episodes, playing: model.episode, picked: pickedSeason)
        ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: 4) {
                if !seasons.seasons.isEmpty {
                    PlayerSeasonSelector(seasons: seasons.seasons, shown: seasons.shown) { pickedSeason = $0 }
                        .padding(.bottom, 4)
                        .id(PlayerSeasonList.selectorID)
                }
                if let next = model.nextEpisode {
                    PlayerSectionHeader(title: "Up next")
                    PlayerEpisodeRow(
                        episode: next,
                        current: false,
                        artwork: model.session.artworkURL,
                        stillWidth: Self.stillWidth,
                        compact: true
                    ) { play(next) }
                    PlayerSectionHeader(title: seasons.shownLabel ?? "All episodes")
                }
                ForEach(seasons.episodes) { episode in
                    PlayerEpisodeRow(
                        episode: episode,
                        current: episode.id == model.episode.id,
                        artwork: model.session.artworkURL,
                        stillWidth: Self.stillWidth,
                        showsSeason: seasons.seasons.isEmpty,
                        compact: true
                    ) { play(episode) }
                        .id(episode.id)
                }
            }
            .padding(.top, 6)
            .onAppear { proxy.scrollTo(model.episode.id, anchor: .center) }
            .onChange(of: model.episode.id) { _, id in
                pickedSeason = nil
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: pickedSeason) {
                seasons.scroll(proxy, playingID: model.episode.id)
            }
        }
    }

    /// Compact rows: a 96-point still (54 high) instead of the watch page's 140.
    private static let stillWidth: CGFloat = 96

    private func play(_ episode: PlayerEpisode) {
        if closesSheet {
            model.closeSheet()
        }
        Task { await model.play(episode: episode) }
    }
}

/// The panel's seasons and the shown season's episodes (`EpisodePanelSeasons`), for the panel and the watch page.
struct PlayerSeasonList {
    static let selectorID = "player-season-selector"

    let seasons: [EpisodePanelSeasons.Season]
    /// nil without a selector (one season, or absolute numbering).
    let shown: Int?
    let episodes: [PlayerEpisode]

    /// "Season 2", "Specials"; nil without a selector.
    var shownLabel: String? {
        seasons.first { $0.number == shown }?.label
    }

    init(episodes all: [PlayerEpisode], playing: PlayerEpisode, picked: Int?) {
        seasons = EpisodePanelSeasons.seasons(all.map(\.panelSeason))
        shown = EpisodePanelSeasons.shownSeason(picked: picked, playing: playing.panelSeason, in: seasons)
        episodes = EpisodePanelSeasons.episodes(all, season: shown, seasonOf: \.panelSeason, numberOf: \.number)
    }

    /// After a season is picked: the playing episode in view when it is in that season, else the season's top.
    func scroll(_ proxy: ScrollViewProxy, playingID: Int64) {
        if episodes.contains(where: { $0.id == playingID }) {
            proxy.scrollTo(playingID, anchor: .center)
        } else {
            proxy.scrollTo(Self.selectorID, anchor: .top)
        }
    }
}

/// Season chips, or a menu when there are more than `EpisodePanelSeasons.chipLimit`.
struct PlayerSeasonSelector: View {
    let seasons: [EpisodePanelSeasons.Season]
    let shown: Int?
    let pick: (Int) -> Void

    var body: some View {
        if EpisodePanelSeasons.usesMenu(seasons) {
            Menu {
                Picker("Season", selection: Binding(get: { shown ?? seasons.first?.number ?? 0 }, set: choose)) {
                    ForEach(seasons, id: \.number) { season in
                        Text("\(season.label) · \(season.count)").tag(season.number)
                    }
                }
            } label: {
                HStack {
                    Text(shownLabel ?? "Season")
                        .font(.footnote.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Season")
            .accessibilityValue(shownLabel ?? "")
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons, id: \.number) { season in
                        chip(season, selected: season.number == shown)
                    }
                }
            }
        }
    }

    private var shownLabel: String? {
        seasons.first { $0.number == shown }?.label
    }

    private func chip(_ season: EpisodePanelSeasons.Season, selected: Bool) -> some View {
        Button {
            choose(season.number)
        } label: {
            Text(season.label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? .black : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.12)), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("\(season.count) episodes")
    }

    private func choose(_ season: Int) {
        Haptics.play(.selection)
        pick(season)
    }
}

/// An episode with its 16:9 still, progress, runtime, filler badge, watched check and the "Playing" highlight.
struct PlayerEpisodeRow: View {
    let episode: PlayerEpisode
    let current: Bool
    var artwork: URL?
    var stillWidth: CGFloat = 140
    /// "S1·E5" in a list of every season; "E5" under a season selector.
    var showsSeason = true
    /// The player panel's tighter row: smaller fonts, one title line, less padding.
    var compact = false
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 10 : 12) {
                PlayerEpisodeStill(episode: episode, width: stillWidth, artwork: artwork, playing: current)
                VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                    HStack(spacing: 6) {
                        Text(showsSeason ? episode.shortLabel : episode.numberLabel)
                            .font((compact ? Font.caption2 : .caption).weight(.bold).monospacedDigit())
                            .foregroundStyle(current ? palette.primary : .white.opacity(0.65))
                        if episode.filler {
                            Text("FILLER")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.orange.opacity(0.85), in: Capsule())
                        }
                        if current {
                            Text("Playing")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.primary, in: Capsule())
                        }
                    }
                    Text(episode.title.isEmpty ? "Episode \(episode.numberLabel.dropFirst())" : episode.title)
                        .font((compact ? Font.footnote : .subheadline).weight(current ? .semibold : .medium))
                        .lineLimit(compact ? 1 : 2)
                        .multilineTextAlignment(.leading)
                    if let detail {
                        Text(detail).font(compact ? .caption2 : .caption).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: episode.seen ? "checkmark.circle.fill" : "circle")
                    .font(compact ? .subheadline : .body)
                    .foregroundStyle(episode
                        .seen ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.white.opacity(0.25)))
            }
            .padding(compact ? 4 : 6)
            .background(
                current ? palette.primary.opacity(0.16) : .white.opacity(0.0001),
                in: RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous)
            )
            .overlay {
                if current {
                    RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous)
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
            if let fraction = EpisodePanelSeasons.progress(
                seen: episode.seen,
                positionMs: episode.positionMs,
                durationMs: episode.durationMs
            ) {
                GeometryReader { geometry in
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
