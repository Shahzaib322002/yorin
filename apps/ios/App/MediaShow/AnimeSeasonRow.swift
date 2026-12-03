import MediaCore
import SwiftUI

/// The anime season row (docs/anime-seasons.md): `S1  S2  S3`, the open season filled, like the TV season chips.
/// Movies, specials and OVAs follow behind a "Movies & more" chip, remembered app-wide.
struct AnimeSeasonRow: View {
    let list: AnimeSeasonList
    let current: Int64?
    let searching: Int64?
    let select: (AnimeSeason) -> Void

    @Environment(\.palette) private var palette
    @AppStorage("anime.seasons.showExtras") private var showExtras = false

    private var currentIsExtra: Bool {
        list.extras.contains { $0.id == current }
    }

    var body: some View {
        let extrasShown = showExtras || currentIsExtra
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(list.seasons) { chip($0) }
                    if !list.extras.isEmpty {
                        if extrasShown {
                            Rectangle()
                                .fill(.primary.opacity(0.15))
                                .frame(width: 1, height: 20)
                                .padding(.horizontal, 2)
                            ForEach(list.extras) { chip($0) }
                        }
                        if !currentIsExtra {
                            extrasToggle(shown: extrasShown)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .onAppear {
                if let current {
                    proxy.scrollTo(current, anchor: .center)
                }
            }
        }
        .padding(.top, 14)
    }

    private func chip(_ season: AnimeSeason) -> some View {
        let selected = season.id == current
        return Button {
            select(season)
        } label: {
            HStack(spacing: 6) {
                if searching == season.id {
                    ProgressView().controlSize(.mini)
                }
                Text(season.label)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? palette.onPrimary : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                if selected {
                    Capsule().fill(palette.primary)
                } else {
                    Capsule().fill(.primary.opacity(0.07))
                }
            }
        }
        .buttonStyle(.plain)
        .id(season.id)
        .accessibilityLabel(accessibilityName(season))
        .accessibilityHint(season.englishTitle ?? season.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func extrasToggle(shown: Bool) -> some View {
        Button {
            Haptics.play(.selection)
            Motion.animate(.snappy(duration: 0.25)) { showExtras.toggle() }
        } label: {
            Label(shown ? "Less" : "Movies & more", systemImage: shown ? "chevron.left" : "plus")
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .overlay { Capsule().strokeBorder(.primary.opacity(0.15)) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(shown ? "Hide movies and specials" : "Show \(list.extras.count) movies and specials")
    }

    /// "Season 3, part 2" for S3 P2; extras read their label.
    private func accessibilityName(_ season: AnimeSeason) -> String {
        guard let number = season.number else { return season.label }
        return season.part.map { "Season \(number), part \($0)" } ?? "Season \(number)"
    }
}

/// The row and its "Not on <source>" card for the show page. Picking a season finds its entry on the page's source
/// and hands it to `switchSeason` (the page rebuilds in place); a miss shows the card, whose button searches every
/// installed anime source like the Relations tab, then falls back to AniList's page.
struct AnimeSeasonSection: View {
    let model: MediaDetailModel
    let switchSeason: (MediaTarget, AnimeSeason, AnimeSeasonList) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var searchingOthers = false

    var body: some View {
        if model.showsSeasonRow, let list = model.franchise {
            VStack(alignment: .leading, spacing: 0) {
                AnimeSeasonRow(
                    list: list,
                    current: model.currentAniListID,
                    searching: model.seasonSearching,
                    select: { select($0, in: list) }
                )
                if let missing = model.seasonMissing {
                    AnimeSeasonMissingCard(
                        season: missing,
                        sourceName: app.media.sourceName(id: model.target.sourceID),
                        searching: searchingOthers,
                        searchOthers: { searchOthers(missing) }
                    )
                }
            }
            .animation(Motion.list, value: model.seasonMissing?.id)
        }
    }

    private func select(_ season: AnimeSeason, in list: AnimeSeasonList) {
        guard season.id != model.currentAniListID, model.seasonSearching == nil else { return }
        Haptics.play(.selection)
        Task {
            guard let hit = await model.findSeason(season, app: app) else {
                Haptics.play(.failure)
                return
            }
            guard hit.url != model.target.url else { return }
            let target = MediaTarget(
                sourceID: model.target.sourceID,
                url: hit.url,
                title: hit.title,
                coverURL: hit.cover,
                kind: .anime
            )
            switchSeason(target, season, list)
        }
    }

    private func searchOthers(_ season: AnimeSeason) {
        guard !searchingOthers else { return }
        Haptics.play(.press)
        searchingOthers = true
        let relation = ShowRelation(
            anilistID: season.id,
            malID: season.malID,
            relation: "SEQUEL",
            type: "ANIME",
            title: season.englishTitle ?? season.title,
            altTitle: season.englishTitle == nil ? nil : season.title,
            cover: season.cover,
            format: season.format,
            status: nil,
            year: season.year,
            episodes: season.episodes
        )
        Task {
            let match = await RelationFinder.find(relation, preferredSourceID: nil, media: app.media)
            searchingOthers = false
            if let match {
                navigate(.mediaDetail(MediaTarget(
                    sourceID: match.sourceID,
                    url: match.item.url,
                    title: match.item.title,
                    coverURL: match.item.cover
                )))
            } else {
                navigate(.mediaAniList(id: season.id, title: relation.title, cover: season.cover))
            }
        }
    }
}

/// "Not on <source>" under the row, with a search across every installed anime source.
struct AnimeSeasonMissingCard: View {
    let season: AnimeSeason
    let sourceName: String
    let searching: Bool
    let searchOthers: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Not on \(sourceName)")
                    .font(.subheadline.weight(.semibold))
                Text(season.englishTitle ?? season.title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(action: searchOthers) {
                HStack(spacing: 6) {
                    if searching {
                        ProgressView().controlSize(.mini).tint(palette.onPrimary)
                    }
                    Text("Search other sources")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.onPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(palette.primary, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(searching)
        }
        .padding(14)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
