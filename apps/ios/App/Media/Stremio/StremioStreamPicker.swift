import MediaCore
import SwiftUI

/// The source picker for add-on streams (`docs/stream-picker.md`): filter chips, the Best match row, then each add-on
/// as a group of its best three streams with "Show all N" (title = quality, subtitle = the add-on's own line), a
/// search field in groups of more than 30. Under the add-ons: "Trailers and links", then the quiet hidden-torrents
/// line.
///
/// It never waits for every provider (`StreamLookup`): each add-on or plugin is a row with a spinner until it answers,
/// its streams appear the moment it does, "Still searching: …" names the ones left, and one that takes too long shows
/// "Timed out" with Retry. Answers are remembered for a few minutes, so opening the list again is instant.
///
/// Torrent streams are listed only with torrent streaming on and its VPN rule met (`TorrentPickerState`): after every
/// web/debrid stream, with a P2P chip; picking one starts it (nothing about torrents is automatic). Otherwise they
/// stay counted in the hidden line. With a TorBox key, every torrent has a TorBox choice: cached ones play as
/// "TB ⚡"; uncached ones are added only on tap. With a Real-Debrid key, every torrent gets an RD choice: account-
/// downloaded ones play as "RD ⚡", while "RD +" explicitly adds the selected file to the account. RD's global
/// cache-check endpoint is disabled, so Yorin cannot pre-label arbitrary shared-cache hits. TorBox wins when both
/// services already report a ready copy.
struct StremioStreamPicker: View {
    let title: String
    /// The title's library url, to remember the add-on picked for it.
    let entryURL: String?
    /// Names what is looked up (title and episode): providers' answers are remembered under it.
    let lookupKey: String
    /// The providers to ask (add-ons, then plugins).
    let jobs: () async -> [StreamProviderJob]
    /// The provider (add-on manifest URL) the title was opened from: listed first, whatever order the others answer in.
    var originID: String?
    /// Anime: each stream shows its Sub/Dub (read from the release text).
    var showsKind = false
    /// Season and episode, to find the episode's file in a season pack torrent.
    var episode: (season: Int, number: Int)?
    /// `.download`: "Download from…": only streams that can be saved (web and TorBox, never P2P torrents).
    var purpose: StreamPickerPurpose = .play
    /// Play pressed with "Ask where to watch": Continue with … and Play best match on top.
    var quickStart: PlayQuickStart?
    let onPick: ([MediaStream]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var lookup: StreamLookup?
    @State private var torrentAvailability: TorrentAvailability = .off
    /// The info hashes TorBox has cached (asked once the list is shown; empty without a key).
    @State private var torBoxCached: Set<String> = []
    @State private var torBoxAvailabilityChecked = false
    /// The info hashes Real-Debrid has cached (asked once the list is shown; empty without a key).
    @State private var realDebridCached: Set<String> = []
    @State private var realDebridAvailabilityChecked = false
    /// The torrent being started (its key), while the engine takes it.
    @State private var startingTorrent: String?
    @State private var startingTorBox = false
    @State private var startingRealDebrid = false
    @State private var torrentAlertTitle = "Couldn't start the torrent"
    @State private var torrentError: String?
    /// The first torrent picked, waiting for the one-time explanation.
    @State private var explainingTorrent: StremioTorrent?
    /// Free space on the device, read when the list opens: P2P rows whose video can't fit are marked.
    @State private var freeBytes: Int64?
    @State private var selection = StreamPicker.Selection()
    @State private var groupState = StreamGroupState()

    var body: some View {
        List {
            if let quickStart, purpose == .play {
                PlayQuickStartSection(quickStart: quickStart)
            }
            if let lookup {
                let result = lookup.result
                let torrentState = TorrentPickerState(
                    result,
                    availability: torrentAvailability,
                    torBoxCached: torBoxCached,
                    torBoxEnabled: TorBoxService.shared.connected && torBoxAvailabilityChecked,
                    realDebridCached: realDebridCached,
                    realDebridEnabled: RealDebridService.shared.connected && realDebridAvailabilityChecked
                )
                let originName = lookup.rows.first { $0.id == originID }?.name
                let groups = StreamLookup.pinned(
                    StremioStreamGroups.groups(
                        playable: result.playable,
                        torrents: torrentState.torrents,
                        torbox: torrentState.torbox,
                        torboxCached: torrentState.torBoxCached,
                        realDebrid: torrentState.realDebrid
                    ),
                    id: originName,
                    key: \.name
                )
                if !groups.isEmpty {
                    streamSections(groups, all: result.streams)
                }
                if purpose == .play, !result.trailers.isEmpty || !result.externalLinks.isEmpty {
                    Section("Trailers and links") {
                        ForEach(result.trailers + result.externalLinks, id: \.url) { link in
                            Button {
                                if let url = URL(string: link.url) {
                                    openURL(url)
                                }
                            } label: {
                                Label(
                                    link.title,
                                    systemImage: link.url.contains("youtube.com")
                                        ? "play.rectangle" : "arrow.up.right.square"
                                )
                            }
                        }
                    }
                    .themedRows()
                }
                providerRows(lookup)
                if purpose == .download {
                    if lookup.isFinished, let why = downloadUnavailable(result, torrentState: torrentState) {
                        ContentUnavailableView(
                            why.title,
                            systemImage: "arrow.down.circle.dotted",
                            description: Text(why.message)
                        )
                        .listRowBackground(Color.clear)
                    }
                } else if lookup.isFinished, groups.isEmpty, result.trailers.isEmpty, result.externalLinks.isEmpty {
                    ContentUnavailableView(
                        "No streams",
                        systemImage: "play.slash",
                        description: Text(
                            lookup.rows.isEmpty
                                ? "Add a Stremio add-on or a plugin in Sources to find streams."
                                : "None of your add-ons or plugins has a stream for this."
                        )
                    )
                    .listRowBackground(Color.clear)
                }
                if let hidden = torrentState.hiddenLine {
                    Section {} footer: {
                        Text(hidden)
                    }
                }
                if !result.problems.isEmpty {
                    Section {} footer: {
                        Text(result.problems.joined(separator: "\n"))
                    }
                }
            }
        }
        .themedBackground()
        .overlay {
            if lookup == nil {
                ProgressView()
            } else if startingTorrent != nil {
                ProgressView(
                    startingTorBox ? "Sending to TorBox…"
                        : startingRealDebrid ? "Sending to Real-Debrid…" : "Starting the torrent…"
                )
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .disabled(startingTorrent != nil)
        .navigationTitle(title)
        .task { await WatchSourceIconCache.prefetch(MediaSourceSwitcher.infos(app: app).map(\.iconURL)) }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if lookup == nil {
                torrentAvailability = purpose == .download ? .off : TorrentStreaming.shared.availability
                freeBytes = TorrentStreaming.shared.freeSpace()
                let made = await StreamLookup.shared(key: lookupKey, jobs: jobs)
                made.originID = originID
                made.start()
                lookup = made
            }
        }
        .task(id: lookup?.result.torrents.count ?? 0) {
            // TorBox and Real-Debrid are asked about the torrents found so far, again whenever more arrive.
            guard let torrents = lookup?.result.torrents, !torrents.isEmpty else { return }
            torBoxAvailabilityChecked = false
            realDebridAvailabilityChecked = false
            async let torbox = TorBoxService.shared.cached(torrents)
            async let realDebrid = RealDebridService.shared.cached(torrents)
            torBoxCached = await torbox
            realDebridCached = await realDebrid
            torBoxAvailabilityChecked = true
            realDebridAvailabilityChecked = true
        }
        .alert(
            torrentAlertTitle,
            isPresented: Binding { torrentError != nil } set: {
                if !$0 {
                    torrentError = nil
                }
            }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(torrentError ?? "")
        }
        .sheet(item: $explainingTorrent) { torrent in
            TorrentExplanationSheet {
                TorrentSettings.shared.acknowledged = true
                explainingTorrent = nil
                start(torrent)
            } cancel: {
                explainingTorrent = nil
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// The providers still searching (a spinner each), the ones that failed or timed out (with Retry), and a quiet
    /// line for the ones that had nothing.
    @ViewBuilder
    private func providerRows(_ lookup: StreamLookup) -> some View {
        let waiting = lookup.orderedRows.filter { $0.state == .searching || lookup.failures.map(\.id).contains($0.id) }
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { row in
                    HStack(spacing: 12) {
                        Text(row.name).lineLimit(1)
                        Spacer()
                        switch row.state {
                        case .searching:
                            ProgressView()
                        case .timedOut, .failed:
                            Text(row.state == .timedOut ? "Timed out" : "Failed")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Retry") { lookup.retry(row.id) }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                        case .answered:
                            EmptyView()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let line = lookup.pendingLine {
                        Text(line)
                    }
                    ForEach(lookup.failures) { row in
                        if case let .failed(why) = row.state {
                            Text("\(row.name): \(why)")
                        }
                    }
                }
            }
            .themedRows()
        }
        let empty = lookup.rows.filter {
            if case let .answered(answer) = $0.state {
                answer.isEmpty && answer.problems.isEmpty
            } else {
                false
            }
        }
        if !empty.isEmpty, lookup.isFinished {
            Section {} footer: {
                Text("No streams from \(empty.map(\.name).joined(separator: ", "))")
            }
        }
    }

    /// Chips, the Best match row (Play's pick: the first web or debrid stream the chips allow; torrents only ever
    /// play when picked), then each add-on collapsed to its best streams (`docs/stream-picker.md`). The List draws
    /// only the rows on screen, so a group of thousands stays smooth.
    @ViewBuilder
    private func streamSections(_ groups: [StremioAddonGroup], all: [MediaStream]) -> some View {
        // Plugins' streams after the add-ons' (`PluginStreamOrder`): Best match is an add-on's while one has a stream.
        let picks = PluginStreamOrder.pluginsLast(
            groups.flatMap { group in group.picks.map { (addon: group.name, pick: $0) } },
            plugins: lookup?.pluginNames ?? []
        ) { $0.addon }
        let factsByPick = Dictionary(
            picks.map { ($0.pick, StreamPicker.facts($0.pick, anime: showsKind)) },
            uniquingKeysWith: { first, _ in first }
        )
        let facts = { (pick: StremioPick) in factsByPick[pick] ?? StreamPicker.facts(pick, anime: showsKind) }
        let facets = StreamPicker.facets(Array(factsByPick.values))
        if !facets.isEmpty {
            Section {
                StreamFilterBar(facets: facets, selection: $selection)
            }
            .themedRows()
        }
        if let best = StreamPicker.bestMatch(
            picks.filter { !$0.pick.isTorrent && isPlayable($0.pick) },
            facts: { facts($0.pick) },
            selection: selection
        ) {
            Section {
                Button {
                    choose(best.pick, addon: best.addon, all: all)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Best match · \(best.addon)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tint)
                        pickLabel(best.pick)
                    }
                }
                .accessibilityIdentifier("streams.bestMatch")
            }
            .themedRows()
        }
        ForEach(groups, id: \.name) { group in
            let expanded = groupState.isExpanded(group.name)
            let visible = StreamPicker.visible(
                group.picks,
                facts: facts,
                selection: selection,
                expanded: expanded,
                query: groupState.query(group.name)
            )
            Section {
                if visible.searchable, expanded {
                    StreamGroupSearch(query: Binding(
                        get: { groupState.query(group.name) },
                        set: { groupState.queries[group.name] = $0 }
                    ))
                }
                ForEach(Array(visible.rows.enumerated()), id: \.offset) { _, item in
                    Button {
                        choose(item, addon: group.name, all: all)
                    } label: {
                        pickLabel(item)
                    }
                    .disabled(!isPlayable(item))
                }
                if visible.filteredOut {
                    Text("None of its \(group.picks.count) streams match the filters")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if visible.canExpand {
                    StreamGroupToggle(expanded: expanded, count: visible.matching) {
                        groupState.toggle(group.name)
                    }
                }
            } header: {
                addonLabel(group)
                    .textCase(nil)
            }
            .themedRows()
        }
    }

    private func pickLabel(_ item: StremioPick) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.quality ?? "Auto").foregroundStyle(.primary)
                switch item {
                case let .web(web):
                    if showsKind, web.stream.kind == .sub || web.stream.kind == .dub {
                        Text(SubDubChoice.title(web.stream.kind))
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.08), in: Capsule())
                    }
                case let .torbox(torrent):
                    TorBoxChip(cached: torBoxCached.contains(torrent.infoHash))
                case let .realDebrid(torrent):
                    RealDebridChip(cached: realDebridCached.contains(torrent.infoHash))
                case .torrent:
                    TorrentP2PChip()
                }
            }
            switch item {
            case let .web(web):
                if let line = web.detailLine {
                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            case let .torbox(torrent):
                let cached = torBoxCached.contains(torrent.infoHash)
                Text(cached
                    ? TorBoxStreams.label(addonName: torrent.addonName) + " · " + torrent.detailLine
                    : TorBoxStreams.label(addonName: torrent.addonName) + " · Not cached; tap to send to TorBox")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            case let .realDebrid(torrent):
                let cached = realDebridCached.contains(torrent.infoHash)
                Text(cached
                    ? RealDebridStreams.label(addonName: torrent.addonName) + " · " + torrent.detailLine
                    : RealDebridStreams.label(addonName: torrent.addonName) + " · Not in RD account; tap to add")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            case let .torrent(torrent):
                Text(torrent.detailLine).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let tooBig = tooBigLine(torrent) {
                    Text(tooBig).font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
        .opacity(isTooBig(item) ? 0.5 : 1)
    }

    /// "Too big · needs 18.2 GB, 8.1 GB free" on a P2P row whose video can't fit (`TorrentSpace`).
    private func tooBigLine(_ torrent: StremioTorrent) -> String? {
        guard let size = TorrentSpace.size(of: torrent), let freeBytes,
              !TorrentSpace.fits(size, free: freeBytes) else { return nil }
        return TorrentSpace.tooBigLine(size: size, free: freeBytes)
    }

    private func isTooBig(_ item: StremioPick) -> Bool {
        if case let .torrent(torrent) = item {
            return tooBigLine(torrent) != nil
        }
        return false
    }

    private func isPlayable(_ item: StremioPick) -> Bool {
        if purpose == .download {
            return switch item {
            case let .web(web): DownloadSources.isDownloadable(web.stream)
            case let .torbox(torrent):
                torBoxCached.contains(torrent.infoHash) && torrent.container != .mkv
            case let .realDebrid(torrent):
                realDebridCached.contains(torrent.infoHash) && torrent.container != .mkv
            case .torrent: false
            }
        }
        if case let .torbox(torrent) = item, !torBoxCached.contains(torrent.infoHash) {
            return true // Queueing does not play the container yet.
        }
        if case let .realDebrid(torrent) = item, !realDebridCached.contains(torrent.infoHash) {
            return true // Adding does not play the container yet.
        }
        let container = switch item {
        case let .web(web): web.stream.container
        case let .torbox(torrent), let .realDebrid(torrent), let .torrent(torrent): torrent.container
        }
        return container != .mkv || PlayerSettings.shared.engine.supportsMKV
    }

    private func addonLabel(_ group: StremioAddonGroup) -> some View {
        let source = WatchSourceInfo.match(provider: group.name, in: MediaSourceSwitcher.infos(app: app))
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    SourceLabel(name: group.name, kind: source?.kind, iconURL: source?.iconURL, size: 22)
                    if group.hasTorrents, !group.hasWeb {
                        TorrentP2PChip()
                    }
                }
                Text(group.qualities).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            [WatchSourceKind.spoken(name: group.name, kind: source?.kind), group.qualities]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        )
    }

    private func choose(_ item: StremioPick, addon: String, all: [MediaStream]) {
        switch item {
        case let .web(web): pick(web, addon: addon, all: all)
        case let .torbox(torrent):
            if torBoxCached.contains(torrent.infoHash) {
                pickTorBox(torrent, all: all)
            } else {
                enqueueTorBox(torrent)
            }
        case let .realDebrid(torrent):
            if realDebridCached.contains(torrent.infoHash) {
                pickRealDebrid(torrent, all: all)
            } else {
                enqueueRealDebrid(torrent)
            }
        case let .torrent(torrent): start(torrent)
        }
    }

    /// An uncached TorBox choice is an explicit queue action, not playback. After TorBox finishes, reopening the
    /// stream list checks availability again and the cached row plays through TorBox's CDN link.
    private func enqueueTorBox(_ torrent: StremioTorrent) {
        Haptics.play(.press)
        startingTorrent = torrent.key
        startingTorBox = true
        Task {
            defer {
                startingTorrent = nil
                startingTorBox = false
            }
            do {
                let added = try await TorBoxService.shared.enqueue(torrent)
                torrentAlertTitle = added ? "Sent to TorBox" : "Already in TorBox"
                torrentError = added
                    ? "TorBox accepted this torrent. It will download when your account has a slot. Once it is cached, reopen the stream list and choose its TB ⚡ row to play. This uses one of TorBox's 60 uncached additions per hour."
                    : "This torrent is already in your TorBox account. Once it is cached, reopen the stream list and choose its TB ⚡ row to play."
            } catch {
                torrentAlertTitle = "Couldn't add to TorBox"
                torrentError = error.localizedDescription
            }
        }
    }

    /// Adds an uncached result to the user's RD account. RD has no global cache probe, so this is an explicit
    /// account add; once RD reports it downloaded, reopening the picker exposes normal RD playback.
    private func enqueueRealDebrid(_ torrent: StremioTorrent) {
        Haptics.play(.press)
        startingTorrent = torrent.key
        startingRealDebrid = true
        Task {
            defer {
                startingTorrent = nil
                startingRealDebrid = false
            }
            do {
                let added = try await RealDebridService.shared.enqueue(torrent, episode: episode)
                torrentAlertTitle = added ? "Sent to Real-Debrid" : "Already in Real-Debrid"
                torrentError = added
                    ? "Real-Debrid accepted this torrent and the selected video file. It will appear as RD ⚡ after the download finishes; reopen the stream list then. If your account is at its active-download limit, RD may keep it queued."
                    : "This torrent is already in your Real-Debrid account (possibly queued or downloading). Wait for it to finish, then reopen the stream list and choose its RD ⚡ row."
            } catch {
                torrentAlertTitle = "Couldn't add to Real-Debrid"
                torrentError = error.localizedDescription
            }
        }
    }

    /// A torrent TorBox has cached: the player resolves TorBox's link when it opens (no explanation: nothing is peer
    /// to peer), with the web streams behind it for failover. The add-on isn't remembered, as for torrents.
    private func pickTorBox(_ torrent: StremioTorrent, all: [MediaStream]) {
        Haptics.play(.press)
        if purpose == .download {
            onPick([TorBoxService.shared.offer(torrent, episode: episode)])
            return
        }
        onPick([TorBoxService.shared.offer(torrent, episode: episode)] + all)
    }

    /// A torrent Real-Debrid has cached: the player resolves Real-Debrid's link when it opens (no explanation:
    /// nothing is peer to peer), with the web streams behind it for failover. The add-on isn't remembered, as for
    /// torrents.
    private func pickRealDebrid(_ torrent: StremioTorrent, all: [MediaStream]) {
        Haptics.play(.press)
        if purpose == .download {
            onPick([RealDebridService.shared.offer(torrent, episode: episode)])
            return
        }
        onPick([RealDebridService.shared.offer(torrent, episode: episode)] + all)
    }

    private func pick(_ item: StremioPlayable, addon: String, all: [MediaStream]) {
        Haptics.play(.press)
        if purpose == .download {
            // The download chooser remembers its own choice (`DownloadSourceMemory`), not the add-on Play uses.
            onPick([item.stream])
            return
        }
        if let entryURL {
            app.media.stremio.remember(addonName: addon, for: entryURL)
        }
        onPick([item.stream] + all.filter { $0 != item.stream })
    }

    /// A torrent the viewer picked: the first time, the one-time explanation (P2P, your IP address) shows first and
    /// "Play" continues. Then it starts (the gate is checked again) and plays on its own, so failover never swaps it
    /// for another stream. The add-on isn't remembered: autoplay stays on web streams.
    private func start(_ torrent: StremioTorrent) {
        Haptics.play(.press)
        // Picked although it doesn't fit: the reason now, nothing starts.
        if let problem = TorrentStreaming.shared.spaceProblem(torrent) {
            torrentAlertTitle = "Couldn't start the torrent"
            torrentError = problem
            return
        }
        guard TorrentSettings.shared.acknowledged else {
            explainingTorrent = torrent
            return
        }
        startingTorrent = torrent.key
        Task {
            defer { startingTorrent = nil }
            do {
                let stream = try await TorrentStreaming.shared.start(torrent, episode: episode)
                onPick([stream])
            } catch {
                torrentAvailability = TorrentStreaming.shared.availability
                torrentAlertTitle = "Couldn't start the torrent"
                torrentError = error.localizedDescription
            }
        }
    }
}

extension StremioStreamPicker {
    /// Why "Download from…" has nothing to offer: no stream, only torrents, or only formats that can't be saved.
    func downloadUnavailable(_ result: StremioStreamResult, torrentState: TorrentPickerState)
        -> DownloadSources.Unavailable? {
        let saveable = result.streams.contains(where: DownloadSources.isDownloadable)
            || torrentState.torbox.contains {
                torrentState.torBoxCached.contains($0.infoHash) && $0.container != .mkv
            }
            || torrentState.realDebrid.contains {
                torrentState.realDebridCached.contains($0.infoHash) && $0.container != .mkv
            }
        guard !saveable else { return nil }
        return DownloadSources.unavailable(result.streams, torrents: result.hiddenTorrents)
    }
}

/// What the stream picker is for: Play (the default) or "Download from…".
enum StreamPickerPurpose {
    case play
    case download
}

/// Cached torrents are playable now; uncached ones can be explicitly queued in TorBox.
struct TorBoxChip: View {
    var cached: Bool

    var body: some View {
        Text(cached ? "\(TorBoxStreams.debridCode) ⚡" : "\(TorBoxStreams.debridCode) +")
            .font(.caption2.weight(.bold))
            .foregroundStyle(cached ? Color.green : Color.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((cached ? Color.green : Color.orange).opacity(0.14), in: Capsule())
            .accessibilityLabel(cached ? "TorBox, cached" : "Add torrent to TorBox")
    }
}

/// RD rows distinguish account-ready playback from an explicit add-to-account action.
struct RealDebridChip: View {
    var cached: Bool

    var body: some View {
        Text(cached ? "\(RealDebridStreams.debridCode) ⚡" : "\(RealDebridStreams.debridCode) +")
            .font(.caption2.weight(.bold))
            .foregroundStyle(cached ? Color.green : Color.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((cached ? Color.green : Color.orange).opacity(0.14), in: Capsule())
            .accessibilityLabel(cached ? "Real-Debrid, downloaded" : "Add torrent to Real-Debrid")
    }
}

/// The "P2P" chip on torrent rows (the desktop's `tags.source = p2p`).
struct TorrentP2PChip: View {
    var body: some View {
        Text("P2P")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange.opacity(0.14), in: Capsule())
            .accessibilityLabel("Peer-to-peer torrent")
    }
}
