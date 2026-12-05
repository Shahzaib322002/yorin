import Foundation
import MangaData
import MediaCore
import MediaRuntime
import SwiftUI

/// One "Watching from" choice: an installed anime source, or the Stremio add-ons.
struct WatchChoice: Identifiable, Hashable, Sendable {
    static let addons = "addons"

    let key: String
    let name: String

    var id: String {
        key
    }

    static func source(_ id: Int64) -> String {
        "source:\(id)"
    }

    static func sourceID(_ key: String) -> Int64? {
        key.hasPrefix("source:") ? Int64(key.dropFirst("source:".count)) : nil
    }
}

/// The chosen source doesn't have the title (or the add-ons can't map it); the entry stays where it was.
struct WatchSourceNotFound: LocalizedError {
    let tried: String
    let current: String

    var errorDescription: String? {
        "\(tried) doesn't have this title. Still watching from \(current)."
    }
}

/// "Watching from": an anime title's source, switchable on its page and in the player. Switching re-maps the stored
/// entry to the new source (the strict match over AniList's titles; the Stremio add-ons through the Kitsu id), keeps
/// progress per episode number (`MediaEpisodeRemap`) and is remembered with the entry itself.
@MainActor
enum MediaSourceSwitcher {
    static let allSources = "All sources"

    static func supports(sourceID: Int64, kind: MediaKind) -> Bool {
        kind == .anime && sourceID != MediaRecord.stremioSourceID
    }

    /// The Stremio add-ons (when one is on for anime), then the installed anime sources.
    static func choices(app: AppModel) async -> [WatchChoice] {
        await app.media.start()
        await app.media.stremio.start()
        let addons = app.media.stremio.animeRefs.isEmpty ? [] : [WatchChoice(
            key: WatchChoice.addons,
            name: "Stremio add-ons"
        )]
        return addons + app.media.sources(for: .anime)
            .map { WatchChoice(key: WatchChoice.source($0.id), name: $0.name) }
    }

    /// The current choice; nil for an AniList-backed title that lists every source and add-on.
    static func current(sourceID: Int64, url: String) -> String? {
        if sourceID == MediaRecord.anilistSourceID {
            return UserDefaults.standard.bool(forKey: AniListTitle.addonsOnlyKey(url)) ? WatchChoice.addons : nil
        }
        return WatchChoice.source(sourceID)
    }

    static func name(of key: String?, in choices: [WatchChoice]) -> String {
        choices.first { $0.key == key }?.name ?? allSources
    }

    /// Moves `media` to `choice`'s source and returns where it lives now.
    /// - Throws: `WatchSourceNotFound` when that source doesn't have the title.
    static func switchTo(_ choice: WatchChoice, media: MediaRecord, currentName: String, app: AppModel) async throws
        -> MediaTarget {
        guard let mediaID = media.id else { throw WatchSourceNotFound(tried: choice.name, current: currentName) }
        let notFound = WatchSourceNotFound(tried: choice.name, current: currentName)
        let ids = await (try? app.database.externalIDs(mediaID: mediaID)) ?? [:]
        let anilist = ids[MediaExternalProvider.anilist].flatMap(Int64.init)
        let mal = ids[MediaExternalProvider.mal].flatMap(Int64.init)
        let sourceID: Int64
        let url: String
        if choice.key == WatchChoice.addons {
            guard let anilist else { throw notFound }
            // Add-ons take Kitsu ids: without one they would find nothing.
            let kitsu = await KitsuMappingClient.shared.entry(anilist: anilist, mal: mal)?.id
            let zipKitsu = await AniZipClient.shared.mappings(for: [MediaExternalProvider.anilist: String(anilist)])?
                .ids["kitsu"]
            guard kitsu != nil || zipKitsu != nil else { throw notFound }
            sourceID = MediaRecord.anilistSourceID
            url = AniListTitle.url(anilist)
        } else {
            guard let target = WatchChoice.sourceID(choice.key) else { throw notFound }
            // AniList identifies the title (`docs/anime-match.md`); without it, the title alone is matched.
            let catalog = await AnimeSourceMatch.basis(anilistID: anilist, title: media.title).catalog
            let wanted = catalog ?? CatalogMedia(id: 0, idMal: mal.map(Int.init), romaji: media.title)
            guard let match = await CatalogMatcher(app: app).matchOn(wanted, sourceID: target) else { throw notFound }
            sourceID = target
            url = match.url
        }
        UserDefaults.standard.set(choice.key == WatchChoice.addons, forKey: AniListTitle.addonsOnlyKey(url))
        let moved = MediaTarget(sourceID: sourceID, url: url, title: media.title, coverURL: media.thumbnailURL)
        if sourceID == media.sourceID, url == media.url {
            return moved
        }
        let (detail, episodes) = try await fetch(sourceID: sourceID, url: url, app: app)
        guard !episodes.isEmpty else { throw notFound }
        try await app.database.moveMedia(
            mediaID: mediaID,
            toSource: sourceID,
            url: url,
            episodes: MediaUpdateStore.records(episodes, mediaID: mediaID)
        )
        var fresh: [String: String] = [:]
        if let id = detail.anilistId {
            fresh[MediaExternalProvider.anilist] = String(id)
        }
        if let id = detail.malId {
            fresh[MediaExternalProvider.mal] = String(id)
        }
        if !fresh.isEmpty {
            try? await app.database.setExternalIDs(mediaID: mediaID, fresh)
        }
        MediaModeStore.shared.libraryChanged()
        return moved
    }

    private static func fetch(
        sourceID: Int64,
        url: String,
        app: AppModel
    ) async throws -> (MediaDetail, [MediaEpisode]) {
        if sourceID == MediaRecord.anilistSourceID {
            guard let id = AniListTitle.id(of: url), let entry = try await AniListCatalogClient.shared.media(id: id)
            else { return (MediaDetail(json: .object([:])), []) }
            let zip = await AniZipClient.shared.mappings(for: [MediaExternalProvider.anilist: String(id)])
            let detail = AniListTitle.detail(entry, extras: zip?.extras ?? [:], english: TitleAliases.shared.englishOn)
            return (detail, detail.episodes)
        }
        guard let host = await app.media.host(for: sourceID) else { return (MediaDetail(json: .object([:])), []) }
        return try await MediaUpdateStore.fetch(host: host, url: url)
    }
}

/// "Watching from: TestMedia ⌄" above Play.
struct WatchingFromMenu: View {
    let choices: [WatchChoice]
    let current: String?
    let switching: Bool
    let onPick: (WatchChoice) -> Void

    var body: some View {
        Menu {
            ForEach(choices) { choice in
                Button {
                    if choice.key != current {
                        onPick(choice)
                    }
                } label: {
                    if choice.key == current {
                        Label(choice.name, systemImage: "checkmark")
                    } else {
                        Text(choice.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("Watching from: \(MediaSourceSwitcher.name(of: current, in: choices))")
                    .font(.subheadline.weight(.semibold))
                if switching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassBackground(.regularMaterial, in: Capsule())
        }
        .disabled(switching)
        .accessibilityIdentifier("media.watchingFrom")
    }
}

extension MediaDetailModel {
    /// Loads the "Watching from" choices for an anime that can switch source.
    func loadWatchChoices(app: AppModel) async {
        guard MediaSourceSwitcher.supports(sourceID: target.sourceID, kind: mediaKind), watchChoices.isEmpty else {
            return
        }
        watchChoices = await MediaSourceSwitcher.choices(app: app)
    }

    var watchFrom: String? {
        MediaSourceSwitcher.current(sourceID: target.sourceID, url: target.url)
    }

    /// The player's "Switch source for this show": re-maps the entry and hands back the session to go on with.
    func playerSourceSwitch(app: AppModel, incognito: Bool) -> PlayerSourceSwitch? {
        guard MediaSourceSwitcher.supports(sourceID: target.sourceID, kind: mediaKind), !watchChoices.isEmpty,
              let media else { return nil }
        let choices = watchChoices
        let currentName = MediaSourceSwitcher.name(of: watchFrom, in: choices)
        return PlayerSourceSwitch(
            choices: choices.map { PlayerSourceChoice(key: $0.key, name: $0.name) },
            current: watchFrom
        ) { key, episode in
            guard let choice = choices.first(where: { $0.key == key }) else {
                throw WatchSourceNotFound(tried: key, current: currentName)
            }
            let target = try await MediaSourceSwitcher.switchTo(
                choice,
                media: media,
                currentName: currentName,
                app: app
            )
            let model = MediaDetailModel(target: target)
            await model.loadStored(database: app.database)
            model.watchChoices = choices
            // The rows survive the move: the same episode number goes on.
            let start = model.episodes.first { $0.episodeNumber == episode.number }?.id
            let next = MediaPlaybackBuilder.playerEpisodes(model.episodes).first { $0.id == start }
            return try await model.session(app: app, episode: next, incognito: incognito).session
        }
    }

    /// "Match with AniList": links the entry to the picked AniList title (and its MAL id), so tracking, the season
    /// row and the Stremio add-ons on for anime (which need the id) work for it.
    func linkAniList(_ entry: CatalogMedia, app: AppModel) async {
        guard let id = media?.id else { return }
        var ids = [MediaExternalProvider.anilist: String(entry.id)]
        if let mal = entry.idMal {
            ids[MediaExternalProvider.mal] = String(mal)
        }
        try? await app.database.setExternalIDs(mediaID: id, ids)
        info = nil
        franchise = nil
        await loadInfo(app: app)
    }
}

/// "Match with AniList": AniList's results for the title, the confident match first.
struct AniListMatchSheet: View {
    let title: String
    let onPick: (CatalogMedia) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [(media: CatalogMedia, score: Int)]?

    init(title: String, onPick: @escaping (CatalogMedia) -> Void) {
        self.title = title
        self.onPick = onPick
        _query = State(initialValue: title)
    }

    /// Best title score first; AniList's order breaks ties.
    nonisolated static func ranked(_ found: [CatalogMedia], titles: [String]) -> [(media: CatalogMedia, score: Int)] {
        let scored = found.enumerated().map { index, media -> (Int, CatalogMedia, Int) in
            let score = titles.flatMap { wanted in media.titles.map { TitleSimilarity.score(wanted, $0) } }.max() ?? 0
            return (index, media, score)
        }
        return scored
            .sorted { ($0.2, -$0.0) > ($1.2, -$1.0) }
            .map { (media: $0.1, score: $0.2) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let results {
                    ForEach(Array(results.enumerated()), id: \.element.media.id) { index, result in
                        Button {
                            onPick(result.media)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                MediaPoster(title: result.media.title, coverURL: result.media.cover)
                                    .frame(width: 44)
                                    .coverFrame(cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    if index == 0, result.score >= CatalogMatchScoring.accept {
                                        Text("Best match").font(.caption.weight(.bold)).foregroundStyle(.tint)
                                    }
                                    Text(AniListTitle.displayTitle(
                                        result.media,
                                        english: TitleAliases.shared.englishOn
                                    ))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    Text(result.media.factsLine(withSeason: false))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if results.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .overlay {
                if results == nil {
                    ProgressView()
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .task(id: query) {
                let text = query.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                results = nil
                let found = await (try? AniListCatalogClient.shared.search(text, adult: false)) ?? []
                guard !Task.isCancelled else { return }
                results = Self.ranked(found, titles: [title, text])
            }
            .navigationTitle("Match with AniList")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
