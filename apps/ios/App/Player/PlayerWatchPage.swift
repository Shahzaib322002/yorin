import SwiftUI

/// Portrait: under the 16:9 video, over an ambient blur of the show's artwork: the title, the stream line, a
/// collapsible synopsis, quick actions, the sub/dub segment, season chips and the episode list with stills.
struct PlayerWatchPage: View {
    let model: PlayerModel

    @State private var synopsisExpanded = false
    @State private var pickedSeason: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let synopsis = model.session.synopsis, !synopsis.isEmpty {
                        synopsisView(synopsis)
                    }
                    actions
                    if model.availableKinds.count > 1 {
                        PlayerKindPicker(model: model)
                    }
                    if model.session.showsEpisodes {
                        episodesHeader
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(model.session.showsEpisodes ? seasonList.episodes : []) { episode in
                            PlayerEpisodeRow(
                                episode: episode,
                                current: episode.id == model.episode.id,
                                artwork: model.session.artworkURL,
                                stillWidth: 140,
                                showsSeason: seasonList.seasons.isEmpty
                            ) {
                                Task { await model.play(episode: episode) }
                            }
                            .id(episode.id)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .onAppear {
                proxy.scrollTo(model.episode.id, anchor: .center)
            }
            .onChange(of: model.episode.id) { _, id in
                pickedSeason = nil
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: pickedSeason) {
                seasonList.scroll(proxy, playingID: model.episode.id)
            }
        }
        .foregroundStyle(.white)
        .background { PlayerAmbientBackdrop(url: model.session.artworkURL) }
    }

    /// Season chips (a menu past six) opening on the playing episode's season, Specials last (`EpisodePanelSeasons`).
    private var seasonList: PlayerSeasonList {
        PlayerSeasonList(episodes: model.episodes, playing: model.episode, picked: pickedSeason)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(model.session.title)
                .font(.title2.weight(.bold))
                .lineLimit(2)
            if model.session.showsEpisodes {
                Text(model.episode.subtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            if let stream = model.activeStream {
                Text([stream.label, stream.quality, stream.kind == .unknown ? nil : stream.kind.title]
                    .compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    private func synopsisView(_ text: String) -> some View {
        Button {
            withAnimation(.snappy) { synopsisExpanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(synopsisExpanded ? nil : 2)
                    .multilineTextAlignment(.leading)
                Text(synopsisExpanded ? "Less" : "More")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityHint(synopsisExpanded ? "Collapses the synopsis" : "Shows the whole synopsis")
    }

    /// Equal tiles, never scrolling sideways (as on Android): all six in a row when each gets 96 points (an iPad),
    /// else two rows of three.
    private var actions: some View {
        let tiles = actionTiles
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(tiles.indices, id: \.self) { index in
                    chip(tiles[index].image, tiles[index].title, tiles[index].sheet).frame(minWidth: 96)
                }
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach([0, 3], id: \.self) { start in
                    GridRow {
                        ForEach(start ..< min(start + 3, tiles.count), id: \.self) { index in
                            chip(tiles[index].image, tiles[index].title, tiles[index].sheet)
                        }
                    }
                }
            }
        }
    }

    private var actionTiles: [(image: String, title: String, sheet: PlayerSheet)] {
        [
            ("gauge.with.needle", model.rate == 1 ? "Speed" : PlayerFormat.rate(model.rate), .speed),
            ("captions.bubble", "Audio & Subs", .audioSubtitles),
            ("slider.horizontal.3", model.quality.isAuto ? "Quality" : model.quality.label, .quality),
            ("server.rack", "Sources", .sources),
            ("moon.zzz", model.sleepTimer == nil ? "Sleep" : "Sleep on", .sleepTimer),
            ("gearshape", "Settings", .settings),
        ]
    }

    @ViewBuilder private var episodesHeader: some View {
        HStack {
            Text("Episodes").font(.headline)
            Spacer()
            Text("\(model.episodes.filter(\.seen).count)/\(model.episodes.count) watched")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.top, 4)
        let list = seasonList
        if !list.seasons.isEmpty {
            PlayerSeasonSelector(seasons: list.seasons, shown: list.shown) { pickedSeason = $0 }
                .id(PlayerSeasonList.selectorID)
        }
    }

    private func chip(_ image: String, _ title: String, _ sheet: PlayerSheet) -> some View {
        Button {
            model.open(sheet)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: image)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, 4)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// The show's artwork, blurred and darkened, so the page takes on its colours; plain dark without artwork.
struct PlayerAmbientBackdrop: View {
    let url: URL?

    var body: some View {
        ZStack {
            Color(white: 0.06)
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                            .blur(radius: 60, opaque: true)
                            .opacity(0.55)
                    }
                }
            }
            LinearGradient(
                colors: [.black.opacity(0.15), .black.opacity(0.55), .black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
