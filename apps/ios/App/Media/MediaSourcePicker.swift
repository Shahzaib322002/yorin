import MediaCore
import MediaRuntime
import SwiftUI

/// "Where to watch E5": step one picks a source (the current one, or another installed source that has the title),
/// step two picks a server and quality from its streams.
struct MediaSourcePicker: View {
    let model: MediaDetailModel
    let episode: PlayerEpisode
    let onPick: ([MediaStream]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if model.isStremio {
            NavigationStack {
                StremioStreamPicker(
                    title: model.isMovie ? "Where to watch" : "Where to watch \(episode.shortLabel)",
                    entryURL: model.target.url,
                    load: { await stremioStreams() },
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

    /// The episode's streams from every stream add-on.
    private func stremioStreams() async -> StremioStreamResult {
        guard let url = model.episodes.first(where: { $0.id == episode.id })?.url, let ref = StremioRef.parse(url)
        else { return StremioStreams.merge([]) }
        return await app.media.stremio.streams(type: ref.type, videoID: ref.id)
    }

    /// The add-ons on for anime, each asked for the Kitsu (or IMDb) id it takes (`docs/stremio-anime.md`).
    private func bridgeStreams() async -> StremioStreamResult {
        guard let mediaID = model.media?.id else { return StremioStreams.merge([]) }
        return await MediaPlaybackBuilder.animeAddonStreams(
            app: app,
            mediaID: mediaID,
            episode: episode,
            movie: model.showKind == .animeFilm,
            title: model.title,
            asked: model.showsSubDub ? model.kind : nil,
            anilistID: model.currentAniListID,
            seasonEpisode: model.episodeOffset > 0 ? max(1, Int(model.displayed(episode).number)) : nil
        )
    }

    /// "Add-on A · Add-on B" for the add-ons on for anime.
    private var animeAddonNames: String {
        let names = app.media.stremio.animeRefs.map(\.name)
        return names.count > 3 ? "\(names.prefix(3).joined(separator: " · ")) +\(names.count - 3)"
            : names.joined(separator: " · ")
    }

    private var sourcesList: some View {
        NavigationStack {
            List {
                if model.isAnime, !app.media.stremio.animeRefs.isEmpty {
                    Section {
                        NavigationLink {
                            StremioStreamPicker(
                                title: "Stremio add-ons",
                                entryURL: nil,
                                load: { await bridgeStreams() },
                                showsKind: true,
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
                                    Text("Stremio add-ons")
                                    Text(animeAddonNames)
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
                    ForEach(sources) { source in
                        NavigationLink {
                            MediaServerList(model: model, episode: episode, sourceID: source.id, onPick: onPick)
                        } label: {
                            HStack {
                                SettingsIcon(systemImage: "play.tv.fill", color: source.isVerified ? .pink : .gray)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name)
                                    Text(source.id == model.target
                                        .sourceID ? "Current source" : "Searches for this title")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !source.isVerified {
                                    Spacer()
                                    UnverifiedBadge()
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Play starts on the last source you used. Pick another one for this episode here.")
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle("Where to watch \(episode.numberLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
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

    var body: some View {
        List {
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
            if streams == nil, error == nil {
                ProgressView("Checking \(app.media.sourceName(id: sourceID))…")
            }
        }
        .navigationTitle(app.media.sourceName(id: sourceID))
        .task { await load() }
    }

    private func row(_ stream: MediaStream) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(stream.label ?? "Server").foregroundStyle(.primary)
                Text([
                    stream.container.rawValue.uppercased(),
                    stream.audioLang,
                    stream.subtitles.isEmpty ? nil : "\(stream.subtitles.count) subtitles",
                ]
                .compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(stream.quality ?? "auto")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.08), in: Capsule())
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
            let url = try await episodeURL(host: host)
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

    /// The episode's URL on this source: the stored one for the current source; otherwise the title is searched and
    /// the closest match's episode with the same number is used.
    private func episodeURL(host: MediaSourceHost) async throws -> String {
        if sourceID == model.target.sourceID, let url = model.episodes.first(where: { $0.id == episode.id })?.url {
            return url
        }
        // An AniList-backed title: the source's strict match, its episode with the same number.
        if model.isAniList, let id = AniListTitle.id(of: model.target.url) {
            let matches = await AniListStreams.sourceMatches(app: app, anilistID: id)
            guard let match = matches.first(where: { $0.sourceID == sourceID }),
                  let found = try await AniListStreams.sourceEpisode(
                      app: app,
                      match: match,
                      number: max(1, Int(episode.number))
                  ) else {
                throw SourceError(method: "search", message: "This source doesn't have \(model.title).")
            }
            return found.url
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
