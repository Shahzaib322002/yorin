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
    var kind: WatchSourceKind?
    /// The source's own icon (its address), when it publishes one.
    var iconURL: String?

    var id: String {
        key
    }

    static func source(_ id: Int64) -> String {
        "source:\(id)"
    }

    /// A CloudStream extension (a Stremio add-on, by its `stremio_addon` row key) searched by title.
    static func addon(_ key: String) -> String {
        "addon:\(key)"
    }

    static func addonKey(_ key: String) -> String? {
        key.hasPrefix("addon:") ? String(key.dropFirst("addon:".count)) : nil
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

/// Writing the switch failed; the entry stays where it was.
struct WatchSourceFailed: LocalizedError {
    let tried: String
    let current: String
    let reason: String

    var errorDescription: String? {
        "Couldn't switch to \(tried) (\(reason)). Still watching from \(current)."
    }
}

/// "Watching from": an anime title's source, switchable on its page and in the player. Switching re-maps the stored
/// entry to the new source (the strict match over AniList's titles; the Stremio add-ons through the Kitsu id), keeps
/// progress per episode number (`MediaEpisodeRemap`) and is remembered with the entry itself.
@MainActor
enum MediaSourceSwitcher {
    static let allSources = "All sources"

    static func supports(sourceID: Int64, kind: MediaKind) -> Bool {
        kind == .anime
    }

    /// The extension an entry moved to by "Watching from" (kept with the entry's own url).
    nonisolated static func extensionKey(url: String) -> String {
        "media.watchExtension.\(url)"
    }

    /// The Stremio add-ons (when one is on for anime), the anime CloudStream extensions (each searched by title),
    /// then the installed anime sources.
    static func choices(app: AppModel) async -> [WatchChoice] {
        await app.media.start()
        await app.media.stremio.start()
        let addons = app.media.stremio.animeRefs.isEmpty ? [] : [WatchChoice(
            key: WatchChoice.addons,
            name: "Stremio add-ons",
            kind: .stremio,
            iconURL: nil
        )]
        let extensions = app.media.stremio.addons
            .filter { $0.ref.isUsable && app.yorinServer.modes(forAddon: $0.key).anime }
            .filter { !StremioSelection.searchCatalogs([$0.ref]).isEmpty }
            .map { WatchChoice(
                key: WatchChoice.addon($0.key),
                name: $0.name,
                kind: .cloudStream,
                iconURL: addonIcon($0, app: app)
            ) }
        return addons + extensions + app.media.sources(for: .anime)
            .map { WatchChoice(
                key: WatchChoice.source($0.id),
                name: $0.name,
                kind: WatchSourceKind.kind(forChoiceKey: WatchChoice.source($0.id), isLocalSource: $0.isAniyomi),
                iconURL: WatchSourceInfo.icon(from: [$0.iconURL?.absoluteString])
            ) }
    }

    /// The icon of an installed add-on: the repository's `iconUrl` for a CloudStream extension, else the manifest's
    /// logo.
    static func addonIcon(_ addon: InstalledStremioAddon, app: AppModel) -> String? {
        WatchSourceInfo.icon(from: [app.yorinServer.iconURL(forAddon: addon.key), addon.manifest.logo])
    }

    /// Every source a stream's label can belong to (installed add-ons, CloudStream extensions and media sources), so
    /// the
    /// player can say where it is playing from.
    static func infos(app: AppModel) -> [WatchSourceInfo] {
        let addons = app.media.stremio.addons.map {
            WatchSourceInfo(
                name: $0.name,
                kind: app.yorinServer.owner(ofAddon: $0.key) == nil ? .stremio : .cloudStream,
                iconURL: addonIcon($0, app: app)
            )
        }
        let sources = app.media.installed.map {
            WatchSourceInfo(
                name: $0.name,
                kind: $0.isAniyomi ? .aniyomi : .extensionSource,
                iconURL: WatchSourceInfo.icon(from: [$0.iconURL?.absoluteString])
            )
        }
        return addons + sources
    }

    /// The current choice; nil for an AniList-backed title that lists every source and add-on.
    static func current(sourceID: Int64, url: String) -> String? {
        if sourceID == MediaRecord.stremioSourceID {
            return UserDefaults.standard.string(forKey: extensionKey(url: url)).map(WatchChoice.addon)
        }
        if sourceID == MediaRecord.anilistSourceID {
            return UserDefaults.standard.bool(forKey: AniListTitle.addonsOnlyKey(url)) ? WatchChoice.addons : nil
        }
        return WatchChoice.source(sourceID)
    }

    static func name(of key: String?, in choices: [WatchChoice]) -> String {
        choices.first { $0.key == key }?.name ?? allSources
    }

    static func kind(of key: String?, in choices: [WatchChoice]) -> WatchSourceKind? {
        choices.first { $0.key == key }?.kind
    }

    /// Moves `media` to `choice`'s source and returns where it lives now.
    /// - Throws: `WatchSourceNotFound` when that source doesn't have the title.
    static func switchTo(_ choice: WatchChoice, media: MediaRecord, currentName: String, app: AppModel) async throws
        -> MediaTarget {
        do {
            return try await move(choice, media: media, currentName: currentName, app: app)
        } catch let error as WatchSourceNotFound {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The move is one transaction: the title is still on its old source.
            throw WatchSourceFailed(tried: choice.name, current: currentName, reason: error.localizedDescription)
        }
    }

    private static func move(_ choice: WatchChoice, media: MediaRecord, currentName: String, app: AppModel) async throws
        -> MediaTarget {
        guard let mediaID = media.id else { throw WatchSourceNotFound(tried: choice.name, current: currentName) }
        let notFound = WatchSourceNotFound(tried: choice.name, current: currentName)
        let ids = await (try? app.database.externalIDs(mediaID: mediaID)) ?? [:]
        let anilist = ids[MediaExternalProvider.anilist].flatMap(Int64.init)
        let mal = ids[MediaExternalProvider.mal].flatMap(Int64.init)
        let sourceID: Int64
        let url: String
        if let key = WatchChoice.addonKey(choice.key) {
            return try await switchToExtension(key, choice: choice, media: media, currentName: currentName, app: app)
        }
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

    /// Searches the CloudStream extension by the anime's titles, takes the strict match (`CloudStreamAnimeMatch`) and
    /// moves the entry to it as a Stremio entry: the same page and streams as when the anime is opened from Movies &
    /// TV, with progress kept per episode number.
    private static func switchToExtension(
        _ key: String,
        choice: WatchChoice,
        media: MediaRecord,
        currentName: String,
        app: AppModel
    ) async throws -> MediaTarget {
        let notFound = WatchSourceNotFound(tried: choice.name, current: currentName)
        guard let mediaID = media.id,
              let addon = app.media.stremio.addons.first(where: { $0.key == key }),
              let answer = await matchOnExtension(addon, media: media, mediaID: mediaID, app: app)
        else { throw notFound }
        let hub = app.media.stremio
        let rows = StremioEntryStore.episodeRecords(answer.meta, mediaID: mediaID)
        guard !rows.isEmpty else { throw notFound }
        let url = StremioLibrary.entryURL(answer.meta)
        try await app.database.moveMedia(
            mediaID: mediaID, toSource: MediaRecord.stremioSourceID, url: url, episodes: rows
        )
        UserDefaults.standard.set(false, forKey: AniListTitle.addonsOnlyKey(url))
        UserDefaults.standard.set(key, forKey: extensionKey(url: url))
        // Play continues on the extension: it is the title's remembered source, over what the old one played from.
        hub.remember(addonName: addon.name, for: url)
        StreamMemory.shared.remember(addon.name, mediaID: mediaID)
        MediaModeStore.shared.libraryChanged()
        return MediaTarget(
            sourceID: MediaRecord.stremioSourceID, url: url, title: media.title, coverURL: media.thumbnailURL
        )
    }

    /// The extension's own entry for the anime: searched by the anime's titles, the strict match
    /// (`CloudStreamAnimeMatch`), then its meta. Shared by "Watching from" and the Play sheet's extension rows.
    static func matchOnExtension(
        _ addon: InstalledStremioAddon,
        media: MediaRecord,
        mediaID: Int64,
        app: AppModel
    ) async -> (meta: StremioMeta, addonKey: String?)? {
        let ids = await (try? app.database.externalIDs(mediaID: mediaID)) ?? [:]
        let catalog = await AnimeSourceMatch.basis(
            anilistID: ids[MediaExternalProvider.anilist].flatMap(Int64.init), title: media.title
        ).catalog
        var titles = [media.title]
        if let catalog {
            titles += catalog.titles.filter { !titles.contains($0) }
        }
        let hub = app.media.stremio
        var candidates: [CloudStreamAnimeMatch.Candidate] = []
        for pair in StremioSelection.searchCatalogs([addon.ref]) {
            for title in titles.prefix(2) {
                let found = await (try? StremioClient.withTimeout(UnifiedSearch.sourceTimeout) {
                    try await hub.catalog(pair.addon, pair.catalog, extras: [(name: "search", value: title)])
                }) ?? []
                candidates += found.map(CloudStreamAnimeMatch.Candidate.init)
            }
        }
        let year = catalog?.startYear ?? media.year
        guard let match = CloudStreamAnimeMatch.best(titles: titles, year: year, candidates: candidates) else {
            return nil
        }
        return await hub.metaAnswer(type: match.type, id: match.id)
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

    private var name: String {
        MediaSourceSwitcher.name(of: current, in: choices)
    }

    private var kind: WatchSourceKind? {
        MediaSourceSwitcher.kind(of: current, in: choices)
    }

    private var iconURL: String? {
        choices.first { $0.key == current }?.iconURL
    }

    /// Bumped once the icons are warmed, so the menu is built again with them (it snapshots when opened).
    @State private var warmed = 0

    var body: some View {
        let _ = warmed
        Menu {
            ForEach(choices) { choice in
                Button {
                    if choice.key != current {
                        onPick(choice)
                    }
                } label: {
                    let title = choice.kind.map { "\(choice.name) · \($0.label)" } ?? choice.name
                    if choice.key == current {
                        Label(title, systemImage: "checkmark")
                    } else if let icon = WatchSourceIconCache.menuImage(choice.iconURL) {
                        Label { Text(title) } icon: { Image(uiImage: icon) }
                    } else {
                        Label(title, systemImage: choice.kind?.symbolName ?? WatchSourceKind.genericSymbolName)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text("Watching from")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if current != nil {
                    SourceLabel(name: name, kind: kind, iconURL: iconURL, size: 22)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if switching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            // A neutral fill with primary text (>= 4.5:1 in light, dark and every palette): the Menu label would
            // otherwise tint the text with the accent.
            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        }
        .tint(.primary)
        .disabled(switching)
        .task(id: choices.map(\.iconURL)) {
            await WatchSourceIconCache.prefetch(choices.map(\.iconURL))
            warmed += 1
        }
        .accessibilityLabel("Watching from \(WatchSourceKind.spoken(name: name, kind: kind))")
        .accessibilityIdentifier("media.watchingFrom")
    }
}

/// The quiet kind badge beside a source's name ("CloudStream"): small, secondary, scales with Dynamic Type and never
/// truncates before the name does.
struct SourceKindCapsule: View {
    let kind: WatchSourceKind

    var body: some View {
        Text(kind.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .accessibilityHidden(true)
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
            choices: choices.map { PlayerSourceChoice(key: $0.key, name: $0.name, kind: $0.kind, iconURL: $0.iconURL) },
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
