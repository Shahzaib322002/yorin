import SwiftUI

/// Portrait: under the 16:9 video, over an ambient blur of the show's artwork: the title, the stream line, a
/// collapsible synopsis, quick actions, the sub/dub segment, season chips and the episode list with stills.
struct PlayerWatchPage: View {
    let model: PlayerModel

    @State private var synopsisExpanded = false
    @State private var season: Int?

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
                        ForEach(model.session.showsEpisodes ? shownEpisodes : []) { episode in
                            PlayerEpisodeRow(
                                episode: episode,
                                current: episode.id == model.episode.id,
                                artwork: model.session.artworkURL,
                                stillWidth: 140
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
                season = model.episode.season
                proxy.scrollTo(model.episode.id, anchor: .center)
            }
            .onChange(of: model.episode.id) { _, id in
                season = model.episode.season
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .foregroundStyle(.white)
        .background { PlayerAmbientBackdrop(url: model.session.artworkURL) }
    }

    private var seasons: [Int] {
        Array(Set(model.episodes.compactMap(\.season))).sorted()
    }

    private var shownEpisodes: [PlayerEpisode] {
        guard seasons.count > 1, let season else { return model.episodes }
        return model.episodes.filter { $0.season == season }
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

    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("gauge.with.needle", model.rate == 1 ? "Speed" : PlayerFormat.rate(model.rate), .speed)
                chip("captions.bubble", "Audio & Subs", .audioSubtitles)
                chip("slider.horizontal.3", model.quality.isAuto ? "Quality" : model.quality.label, .quality)
                chip("server.rack", "Sources", .sources)
                chip("moon.zzz", model.sleepTimer == nil ? "Sleep" : "Sleep on", .sleepTimer)
                chip("gearshape", "Settings", .settings)
            }
        }
        .scrollClipDisabled()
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
        if seasons.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons, id: \.self) { value in
                        Button {
                            Haptics.play(.selection)
                            season = value
                        } label: {
                            Text("Season \(value)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(season == value ? .black : .white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    season == value ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.12)),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func chip(_ image: String, _ title: String, _ sheet: PlayerSheet) -> some View {
        Button {
            model.open(sheet)
        } label: {
            ReaderControlLabel(systemImage: image, title: title)
        }
        .buttonStyle(.plain)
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
