import MediaCore
import MediaRuntime
import SwiftUI

/// "Where to watch E5": step one picks a source (the current one, or another installed source that has the title),
/// step two picks a server and quality from its streams.
struct MediaSourcePicker: View {
    let model: MediaDetailModel
    let episode: PlayerEpisode
    /// `.download`: "Download from…", listing only streams that can be saved; picking one downloads it.
    var purpose: StreamPickerPurpose = .play
    /// Play pressed with "Ask where to watch": Continue with … and Play best match on top.
    var quickStart: PlayQuickStart?
    let onPick: ([MediaStream]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The "Watching from" choices (the single list of sources); loaded here when the page has not yet.
    @State private var choices: [WatchChoice] = []

    private var stremioTitle: String {
        if purpose == .download {
            return model.isMovie ? "Download from…" : "Download \(episode.shortLabel) from…"
        }
        return model.isMovie ? "Where to watch" : "Where to watch \(episode.shortLabel)"
    }

    var body: some View {
        if model.isStremio, model.asksAnimeSources(season: episode.season), !animeSources.isEmpty {
            stremioAnimeList
        } else if model.isStremio {
            NavigationStack {
                StremioStreamPicker(
                    title: stremioTitle,
                    entryURL: model.target.url,
                    lookupKey: MediaDetailModel.stremioLookupKey(
                        entryURL: model.target.url,
                        ref: episodeURL.flatMap(StremioRef.parse)
                    ),
                    jobs: { await stremioJobs() },
                    originID: model.stremioOriginURL,
                    episode: torrentEpisode,
                    purpose: purpose,
                    quickStart: quickStart,
                    onPick: onPick
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        } else {
            sourcesList
        }
    }

    /// The installed anime sources (a Stremio title stored as anime, `docs/stremio-anime-detect.md`).
    private var animeSources: [MediaHub.SourceSummary] {
        purpose == .play ? app.media.sources(for: .anime) : []
    }

    /// A Stremio anime: the add-ons and plugins as for any Stremio title, then each anime source matched through
    /// AniList.
    private var stremioAnimeList: some View {
        NavigationStack {
            List {
                if let quickStart {
                    PlayQuickStartSection(quickStart: quickStart)
                }
                Section {
                    NavigationLink {
                        StremioStreamPicker(
                            title: stremioTitle,
                            entryURL: model.target.url,
                            lookupKey: MediaDetailModel.stremioLookupKey(
                                entryURL: model.target.url,
                                ref: episodeURL.flatMap(StremioRef.parse)
                            ),
                            jobs: { await stremioJobs() },
                            originID: model.stremioOriginURL,
                            episode: torrentEpisode,
                            purpose: purpose,
                            onPick: onPick
                        )
                    } label: {
                        HStack {
                            SettingsIcon(systemImage: "puzzlepiece.extension.fill", color: .purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Add-ons & plugins")
                                Text("Stremio add-ons and plugins for this title")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .themedRows()
                Section {
                    sourceRows
                } header: {
                    Text("Anime sources")
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle(stremioTitle)
            .navigationBarTitleDisplayMode(.inline)
            .task { await loadChoices() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    /// Season and episode for a season pack torrent; nil for movies and unnumbered seasons.
    private var torrentEpisode: (season: Int, number: Int)? {
        guard !model.isMovie, let season = episode.season, episode.number >= 1 else { return nil }
        return (season, Int(episode.number))
    }

    private var episodeURL: String? {
        model.episodes.first(where: { $0.id == episode.id })?.url
    }

    /// Every stream add-on that answers the episode, then every plugin (movies and TV episodes with a TMDB id,
    /// `docs/NUVIO_PLUGINS.md`), each its own row.
    private func stremioJobs() async -> [StreamProviderJob] {
        guard let url = episodeURL, let ref = StremioRef.parse(url) else { return [] }
        return await StreamJobs.stremio(
            app: app,
            ref: ref,
            mediaID: model.media?.id,
            cinemetaTMDB: model.cinemeta?.tmdbID,
            cinemetaIMDb: model.cinemeta?.imdbID,
            titleKey: model.target.url,
            name: model.title,
            year: model.year.flatMap { Int($0.prefix(4)) },
            season: episode.season,
            number: episode.number
        ) { tmdbID in pluginTitle(ref, tmdbID: tmdbID) }
    }

    /// What SkyStream plugins search for (`docs/CLOUDSTREAM_SKYSTREAM.md`): the title, Cinemeta's name when it
    /// differs, the year and the ids.
    private func pluginTitle(_ ref: StremioRef, tmdbID: String) -> SkyStreamTitle {
        let title = model.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let other = model.cinemeta?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let imdb = model.cinemeta?.imdbID ?? ref.id.split(separator: ":").first.map(String.init)
        return SkyStreamTitle(
            title: title.isEmpty ? other ?? "" : title,
            originalTitle: other.flatMap { $0.isEmpty || $0.caseInsensitiveCompare(title) == .orderedSame ? nil : $0 },
            year: model.year.flatMap { Int($0.prefix(4)) },
            tmdbId: tmdbID,
            imdbId: imdb.flatMap { $0.hasPrefix("tt") ? $0 : nil }
        )
    }

    /// Every add-on that answers anime ids (each asked for the Kitsu, MAL or IMDb id it takes) and every plugin (by
    /// the TMDB id ani.zip maps the entry to): `docs/stremio-anime.md`.
    private func animeJobs() async -> [StreamProviderJob] {
        await StreamJobs.anime(
            app: app,
            mediaID: model.media?.id,
            episode: episode,
            movie: model.showKind == .animeFilm,
            title: model.title,
            asked: model.showsSubDub ? model.kind : nil,
            anilistID: model.currentAniListID,
            seasonEpisode: model.episodeOffset > 0 ? max(1, Int(model.displayed(episode).number)) : nil
        )
    }

    /// "Add-on A · Plugin B" for the add-ons and plugins asked for anime.
    private var animeProviderNames: String {
        let plugins = app.media.plugins
        var seen = Set<String>()
        let names = (app.media.stremio.animeRefs.map(\.name) + (plugins.providers(.tv) + plugins.providers(.movie))
            .filter { seen.insert($0.key).inserted }.map(\.name))
        return names.count > 3 ? "\(names.prefix(3).joined(separator: " · ")) +\(names.count - 3)"
            : names.joined(separator: " · ")
    }

    private var hasAnimeProviders: Bool {
        let plugins = app.media.plugins
        return !app.media.stremio.animeRefs.isEmpty || plugins.anyEnabled(.tv) || plugins.anyEnabled(.movie)
    }

    private var sourcesList: some View {
        NavigationStack {
            List {
                if let quickStart, purpose == .play {
                    PlayQuickStartSection(quickStart: quickStart)
                }
                if model.isAnime, hasAnimeProviders {
                    Section {
                        NavigationLink {
                            StremioStreamPicker(
                                title: "Add-ons & plugins",
                                entryURL: nil,
                                lookupKey: "anime|\(model.target.url)|\(model.currentAniListID ?? 0)|\(episode.number)",
                                jobs: { await animeJobs() },
                                showsKind: true,
                                episode: torrentEpisode,
                                onPick: { streams in
                                    // A sub or dub stream picked here becomes the title's choice, as for sources.
                                    if model.showsSubDub, let kind = streams.first?.kind, kind == .sub || kind == .dub {
                                        model.chooseKind(kind)
                                    }
                                    onPick(streams)
                                }
                            )
                        } label: {
                            HStack {
                                SettingsIcon(systemImage: "puzzlepiece.extension.fill", color: .purple)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add-ons & plugins")
                                    Text(animeProviderNames)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .themedRows()
                }
                Section {
                    sourceRows
                } footer: {
                    Text("Play starts on the last source you used. Pick another one for this episode here.")
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle("Where to watch \(episode.numberLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .task { await WatchSourceIconCache.prefetch(MediaSourceSwitcher.infos(app: app).map(\.iconURL)) }
            .task { await loadChoices() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func loadChoices() async {
        guard model.isAnime || model.asksAnimeSources(season: episode.season), purpose == .play, choices.isEmpty
        else { return }
        choices = model.watchChoices.isEmpty ? await MediaSourceSwitcher.choices(app: app) : model.watchChoices
    }

    /// The rows of the "Watching from" menu (minus the plain add-ons, which are the "Add-ons & plugins" row): the
    /// current source first. Before the choices load, the installed sources show as they did.
    private var rows: [PlaySourceRows.Row] {
        guard purpose == .play, model.isAnime || model.isStremio, !choices.isEmpty else {
            return PlaySourceRows.rows(
                choices: sources.map {
                    .init(
                        key: WatchChoice.source($0.id),
                        name: $0.name,
                        kind: $0.isAniyomi ? .aniyomi : .extensionSource,
                        iconURL: WatchSourceInfo.icon(from: [$0.iconURL?.absoluteString])
                    )
                },
                current: WatchChoice.source(model.target.sourceID),
                anime: model.isAnime
            )
        }
        return PlaySourceRows.rows(
            choices: choices.map { .init(key: $0.key, name: $0.name, kind: $0.kind, iconURL: $0.iconURL) },
            current: model.watchFrom,
            anime: model.isAnime
        )
    }

    private var sourceRows: some View {
        ForEach(rows) { row in
            if let key = WatchChoice.addonKey(row.choice.key) {
                NavigationLink {
                    extensionStreams(key: key, name: row.choice.name)
                } label: {
                    rowLabel(row, verified: true)
                }
            } else if let id = WatchChoice.sourceID(row.choice.key) {
                NavigationLink {
                    MediaServerList(model: model, episode: episode, sourceID: id, onPick: onPick)
                } label: {
                    rowLabel(
                        row,
                        verified: app.media.sources(for: model.target.kind == .anime ? .anime : .moviesTV)
                            .first { $0.id == id }?.isVerified ?? true
                    )
                }
            }
        }
    }

    private func rowLabel(_ row: PlaySourceRows.Row, verified: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                SourceLabel(name: row.choice.name, kind: row.choice.kind, iconURL: row.choice.iconURL, size: 26)
                    .font(.body)
                Text(row.caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !verified {
                Spacer()
                UnverifiedBadge()
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// One CloudStream extension's streams for the episode: its own entry found by title (the strict match "Watching
    /// from" uses), then that entry's episode. Picking one remembers the extension for the title, as choosing it in
    /// "Watching from" does.
    private func extensionStreams(key: String, name: String) -> some View {
        StremioStreamPicker(
            title: name,
            entryURL: nil,
            lookupKey: "ext|\(key)|\(model.target.url)|\(model.currentAniListID ?? 0)|\(episode.number)",
            jobs: { await extensionJobs(key: key) },
            showsKind: true,
            episode: torrentEpisode,
            onPick: { streams in
                if let addon = app.media.stremio.addons.first(where: { $0.key == key }) {
                    app.media.stremio.remember(addonName: addon.name, for: model.target.url)
                    if let id = model.media?.id {
                        StreamMemory.shared.remember(addon.name, mediaID: id)
                    }
                }
                onPick(streams)
            }
        )
    }

    private func extensionJobs(key: String) async -> [StreamProviderJob] {
        let hub = app.media.stremio
        await hub.start()
        guard let addon = hub.addons.first(where: { $0.key == key }), let media = model.media, let mediaID = media.id
        else { return [] }
        let number = model.episodeOffset > 0 ? model.displayed(episode).number : episode.number
        let title = model.title
        let asked = model.showsSubDub ? model.kind : nil
        let app = app
        return [StreamProviderJob(
            id: addon.ref.manifestURL,
            name: addon.name,
            timeout: hub.lookupTimeout(for: addon.ref)
        ) {
            guard let answer = await MediaSourceSwitcher.matchOnExtension(
                addon, media: media, mediaID: mediaID, app: app
            ) else { throw ExtensionTitleNotFound(name: addon.name) }
            let episodes = StremioLibrary.episodes(answer.meta)
            guard let found = episodes
                .first(where: { $0.number == number }) ?? (answer.meta.isMovie ? episodes.first : nil),
                let ref = StremioRef.parse(found.url) else { throw ExtensionTitleNotFound(name: addon.name) }
            let result = try await hub.streams(from: addon.ref, type: ref.type, videoID: ref.id)
            return AnimeStremio.classified(result, title: title, asked: asked)
        }]
    }

    private var sources: [MediaHub.SourceSummary] {
        let mode: MediaMode = model.target.kind == .anime ? .anime : .moviesTV
        let all = app.media.sources(for: mode)
        return all.filter { $0.id == model.target.sourceID } + all.filter { $0.id != model.target.sourceID }
    }
}

/// Step two: one source's streams for the episode, by sub/dub, each with its server and quality.
private struct MediaServerList: View {
    let model: MediaDetailModel
    let episode: PlayerEpisode
    let sourceID: Int64
    let onPick: ([MediaStream]) -> Void

    @Environment(AppModel.self) private var app
    @State private var streams: [MediaStream]?
    @State private var error: String?
    @State private var hiddenCount = 0
    /// How the source's entry was found (anime on another source, `docs/anime-match.md`).
    @State private var entry: EntryState?
    @State private var choosing = false

    /// The anime's entry on this source: matched through AniList, not found, or the user's pick from the source's
    /// own search when AniList couldn't help.
    private enum EntryState {
        case matched(CatalogMatch, catalog: CatalogMedia?)
        case notFound(CatalogMedia)
        case search(label: String, results: [MediaItem])
    }

    var body: some View {
        List {
            Section {
                sourceHeader
            }
            .themedRows()
            entrySection
            if let streams {
                ForEach(groups(streams), id: \.kind) { group in
                    Section(group.kind.title) {
                        ForEach(Array(group.streams.enumerated()), id: \.offset) { _, stream in
                            Button {
                                Haptics.play(.press)
                                // A sub or dub server picked here becomes the title's choice.
                                if model.isAnime, group.kind == .sub || group.kind == .dub,
                                   !SubDubChoice.isMultiAudio(stream) {
                                    model.chooseKind(group.kind)
                                }
                                onPick([stream] + streams.filter { $0 != stream })
                            } label: {
                                row(stream)
                            }
                            .disabled(stream.container == .mkv && !PlayerSettings.shared.engine.supportsMKV)
                        }
                    }
                    .themedRows()
                }
                if streams.isEmpty {
                    ContentUnavailableView(
                        "No streams",
                        systemImage: "play.slash",
                        description: Text("This source has no streams for \(episode.numberLabel).")
                    )
                }
            } else if let error {
                ContentUnavailableView(
                    "Couldn't check",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            }
        }
        .themedBackground()
        .overlay {
            if streams == nil, error == nil, !waitsForChoice {
                ProgressView("Checking \(app.media.sourceName(id: sourceID))…")
            }
        }
        .navigationTitle(app.media.sourceName(id: sourceID))
        .navigationBarTitleDisplayMode(.inline)
        .task { await WatchSourceIconCache.prefetch(MediaSourceSwitcher.infos(app: app).map(\.iconURL)) }
        .task { await load() }
        .sheet(isPresented: $choosing) {
            AnimeEntryPicker(sourceID: sourceID, title: model.title, catalog: catalog) { item in
                Task { await pickEntry(item) }
            }
        }
    }

    private var catalog: CatalogMedia? {
        switch entry {
        case let .matched(_, catalog): catalog
        case let .notFound(catalog): catalog
        default: nil
        }
    }

    private var waitsForChoice: Bool {
        switch entry {
        case .notFound, .search: true
        default: false
        }
    }

    @ViewBuilder private var entrySection: some View {
        let source = app.media.sourceName(id: sourceID)
        switch entry {
        case let .matched(match, catalog):
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Matched: \(match.title) · \(source)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(match.score.map { AnimeMatch.Match(url: match.url, score: $0, verified: match.verified)
                            .confidenceLabel
                    } ?? "Picked before")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if catalog != nil {
                        Button("Not right? Choose another") { choosing = true }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("media.whereToWatch.chooseAnother")
                    }
                }
                .padding(.vertical, 2)
            }
            .themedRows()
        case let .notFound(catalog):
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Couldn't find \(catalog.title) on \(source)")
                        .font(.subheadline.weight(.semibold))
                    Button("Choose manually") { choosing = true }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            .themedRows()
        case let .search(label, results):
            Section {
                ForEach(results) { item in
                    Button {
                        Task { await pickEntry(item) }
                    } label: {
                        AnimeEntryRow(item: item)
                    }
                    .buttonStyle(.plain)
                }
                if results.isEmpty {
                    Text("No results on \(source).").foregroundStyle(.secondary)
                }
            } header: {
                Label(label, systemImage: "exclamationmark.triangle")
                    .textCase(nil)
                    .accessibilityIdentifier("media.whereToWatch.fallback")
            }
            .themedRows()
        case nil:
            EmptyView()
        }
    }

    /// The source being asked, with its real icon and kind, as the add-on groups are headed in "Where to watch".
    private var sourceHeader: some View {
        let installed = app.media.installed.first { $0.id == sourceID }
        return SourceLabel(
            name: app.media.sourceName(id: sourceID),
            kind: (installed?.isAniyomi ?? false) ? .aniyomi : .extensionSource,
            iconURL: WatchSourceInfo.icon(from: [installed?.iconURL?.absoluteString]),
            size: 26
        )
        .font(.body.weight(.semibold))
    }

    /// Quality as the title with the server beside it, the details under it: as the add-on streams are listed.
    private func row(_ stream: MediaStream) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(stream.quality ?? "Auto").foregroundStyle(.primary)
                if let server = stream.label, !server.isEmpty {
                    Text(server)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
            }
            Text([
                stream.container.rawValue.uppercased(),
                stream.audioLang,
                stream.subtitles.isEmpty ? nil : "\(stream.subtitles.count) subtitles",
            ]
            .compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private struct Group {
        let kind: StreamKind
        let streams: [MediaStream]
    }

    private func groups(_ streams: [MediaStream]) -> [Group] {
        let first: [StreamKind] = model.kind == .dub ? [.dub, .sub] : [.sub, .dub]
        return (first + [.raw, .unknown]).compactMap { kind in
            let matching = streams.filter { SubDubChoice.effectiveKind($0) == kind }
            return matching.isEmpty ? nil : Group(kind: kind, streams: matching)
        }
    }

    private func load() async {
        guard let host = await app.media.host(for: sourceID) else {
            error = "This source isn't installed."
            return
        }
        do {
            let url: String
            if sourceID != model.target.sourceID, model.isAnime {
                guard let found = try await animeEpisodeURL(host: host) else { return }
                url = found
            } else {
                url = try await episodeURL(host: host)
            }
            streams = try await videoSources(host: host, url: url)
        } catch let challenge as ChallengeRequired {
            error = challenge.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The streams in the title's kind (asked as the category and in the address for sources that read it there),
    /// and for anime with both, the other kind's too, so either can be picked. The other kind failing is fine.
    private func videoSources(host: MediaSourceHost, url: String) async throws -> [MediaStream] {
        let wanted = model.kind
        let kinds: [StreamKind] = model.showsSubDub ? [wanted, wanted == .dub ? .sub : .dub] : [wanted]
        var merged: [MediaStream] = []
        var firstError: Error?
        for (index, kind) in kinds.enumerated() {
            do {
                let list = try await host.getVideoSources(
                    episodeUrl: SubDubChoice.episodeURL(url, kind: kind),
                    options: MediaCallOptions(category: MediaPlaybackBuilder.category(kind))
                )
                merged += list.filter { stream in !merged.contains { $0.url == stream.url } }
            } catch {
                if index == 0 {
                    firstError = error
                }
            }
        }
        if merged.isEmpty, let firstError {
            throw firstError
        }
        return merged
    }

    /// An anime's episode on this (not current) source: AniList identifies the title and the source's entry is
    /// matched automatically; nil while the user picks (no confident match, or AniList couldn't help).
    private func animeEpisodeURL(host: MediaSourceHost) async throws -> String? {
        let anilistID = model.isAniList ? AniListTitle.id(of: model.target.url).map(Int64.init) : model.currentAniListID
        let found = await AnimeSourceMatch.basis(anilistID: anilistID, title: model.title)
        guard let catalog = found.catalog else {
            let label = found.basis.fallbackLabel(source: app.media.sourceName(id: sourceID)) ?? ""
            let results = try await AnimeSourceMatch.search(host: host, query: model.title, catalog: nil)
            entry = .search(label: label, results: results)
            return nil
        }
        guard let match = await AnimeSourceMatch.match(app: app, catalog: catalog, sourceID: sourceID) else {
            entry = .notFound(catalog)
            return nil
        }
        entry = .matched(match, catalog: catalog)
        return try await sourceEpisodeURL(match)
    }

    /// The matched entry's episode with this episode's number within the AniList entry.
    private func sourceEpisodeURL(_ match: CatalogMatch) async throws -> String {
        let number = model.isAniList ? episode.number : model.displayed(episode).number
        guard let found = try await AniListStreams.sourceEpisode(app: app, match: match, number: max(1, Int(number)))
        else {
            throw SourceError(method: "getEpisodes", message: "\(match.title) has no \(episode.numberLabel) here.")
        }
        return found.url
    }

    /// The user's pick from the source's results: remembered when AniList knew the title, then its streams.
    private func pickEntry(_ item: MediaItem) async {
        Haptics.play(.press)
        let catalog = catalog
        if let catalog {
            await AnimeSourceMatch.choose(app: app, catalog: catalog, sourceID: sourceID, url: item.url)
        }
        let match = CatalogMatch(
            sourceID: sourceID,
            sourceName: app.media.sourceName(id: sourceID),
            url: item.url,
            title: item.title,
            cover: item.cover,
            verified: false,
            score: nil
        )
        entry = .matched(match, catalog: catalog)
        streams = nil
        error = nil
        guard let host = await app.media.host(for: sourceID) else {
            error = "This source isn't installed."
            return
        }
        do {
            streams = try await videoSources(host: host, url: sourceEpisodeURL(match))
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The episode's URL on this source: the stored one for the current source; otherwise the title is searched and
    /// the closest match's episode with the same number is used.
    private func episodeURL(host: MediaSourceHost) async throws -> String {
        if sourceID == model.target.sourceID, let url = model.episodes.first(where: { $0.id == episode.id })?.url {
            return url
        }
        let results = try await host.search(query: model.title, page: 1)
        let wanted = model.title.lowercased()
        guard let match = results.first(where: { $0.title.lowercased() == wanted }) ?? results.first else {
            throw SourceError(method: "search", message: "This source doesn't have \(model.title).")
        }
        let episodes = try await host.getEpisodes(url: match.url)
        guard let found = episodes.first(where: { $0.number == episode.number }) else {
            throw SourceError(method: "getEpisodes", message: "\(match.title) has no \(episode.numberLabel) here.")
        }
        return found.url
    }
}

/// The badge for sources from a repo we don't verify (Zangetsu format, user-added).
struct UnverifiedBadge: View {
    var body: some View {
        Label("Unverified", systemImage: "exclamationmark.shield.fill")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.orange.opacity(0.14), in: Capsule())
            .accessibilityLabel("Unverified source")
    }
}

/// The extension has no entry (or no such episode) for this title.
private struct ExtensionTitleNotFound: LocalizedError {
    let name: String

    var errorDescription: String? {
        "\(name) doesn't have this episode"
    }
}
