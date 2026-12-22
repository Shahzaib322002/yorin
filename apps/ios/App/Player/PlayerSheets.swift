import MediaCore
import SwiftUI

/// A panel's content, the same in the landscape side panel and the portrait sheet.
struct PlayerSheetContent: View {
    let sheet: PlayerSheet
    let model: PlayerModel

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
            }
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { model.closeSheet() }
                        .fontWeight(.semibold)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .tint(.white)
        .foregroundStyle(.white)
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .speed: PlayerSpeedPanel(model: model)
        case .quality: PlayerQualityPanel(model: model)
        case .sources: PlayerSourcesPanel(model: model)
        case .audioSubtitles: PlayerTracksPanel(model: model)
        case .episodes: PlayerEpisodesPanel(model: model)
        case .settings: PlayerSettingsPanel(model: model, settings: model.settings)
        case .subtitleStyle: PlayerSubtitleStylePanel(model: model)
        case .onlineSubtitles: PlayerOnlineSubtitlesPanel(model: model)
        case .sleepTimer: PlayerSleepTimerPanel(model: model)
        }
    }
}

/// The landscape panel: dark glass on the right, over the video.
struct PlayerSidePanel: View {
    let sheet: PlayerSheet
    let model: PlayerModel

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.25)
                .contentShape(Rectangle())
                .onTapGesture { model.closeSheet() }
            PlayerSheetContent(sheet: sheet, model: model)
                .frame(width: 360)
                .background { ReaderGlass(shape: Rectangle(), tint: 0.55) }
                .transition(.move(edge: .trailing))
        }
        .ignoresSafeArea()
    }
}

/// A row with a check mark for the current choice.
struct PlayerChoiceRow: View {
    let title: String
    var detail: String?
    let selected: Bool
    var kind: WatchSourceKind?
    var iconURL: String?
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if kind != nil {
                        SourceLabel(name: title, kind: kind, iconURL: iconURL, size: 22, onDark: true)
                            .font(.body.weight(selected ? .semibold : .regular))
                    } else {
                        Text(title).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                    }
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").fontWeight(.semibold)
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .background(.white.opacity(selected ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([WatchSourceKind.spoken(name: title, kind: kind), detail].compactMap(\.self)
            .joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PlayerSectionHeader: View {
    let title: String
    /// The source the section lists: its icon and kind show beside the name.
    var source: WatchSourceInfo?

    var body: some View {
        Group {
            if let source {
                SourceLabel(name: title, kind: source.kind, iconURL: source.iconURL, size: 22, onDark: true)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WatchSourceKind.spoken(name: title, kind: source?.kind))
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Speed

struct PlayerSpeedPanel: View {
    let model: PlayerModel

    static let presets: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    var body: some View {
        VStack(spacing: 16) {
            Text(PlayerFormat.rate(model.rate))
                .font(.largeTitle.monospacedDigit().weight(.bold))
                .contentTransition(.numericText())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                ForEach(Self.presets, id: \.self) { rate in
                    Button {
                        Haptics.play(.selection)
                        model.setRate(rate)
                    } label: {
                        Text(PlayerFormat.rate(rate))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(.white.opacity(model.rate == rate ? 0.3 : 0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Slider(
                value: Binding(get: { Double(model.rate) }, set: { model.setRate(Float(($0 * 20).rounded() / 20)) }),
                in: 0.25 ... 3
            ) {
                Text("Speed")
            } minimumValueLabel: {
                Image(systemName: "tortoise.fill")
            } maximumValueLabel: {
                Image(systemName: "hare.fill")
            }
            Text("Long-press the video to play at 2× while held.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.top, 8)
        .animation(.default, value: model.rate)
    }
}

// MARK: - Quality

struct PlayerQualityPanel: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 8) {
            if !model.qualities.isEmpty {
                ForEach(model.qualities) { quality in
                    PlayerChoiceRow(
                        title: quality.label,
                        detail: quality.isAuto ? "Adapts to your connection" : bitrate(quality.bandwidth),
                        selected: model.quality == quality
                    ) { model.selectQuality(quality) }
                }
            } else if model.qualityStreams.count > 1 {
                ForEach(model.qualityStreams, id: \.url) { stream in
                    PlayerChoiceRow(
                        title: stream.quality ?? "Default",
                        detail: stream.label,
                        selected: stream == model.activeStream
                    ) { model.select(stream) }
                }
            } else {
                Text("This stream has a single quality.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 20)
            }
        }
        .padding(.top, 8)
    }

    private func bitrate(_ bandwidth: Int) -> String {
        bandwidth >= 1_000_000
            ? String(format: "%.1f Mbps", Double(bandwidth) / 1_000_000)
            : "\(bandwidth / 1000) kbps"
    }
}

// MARK: - Sources

/// The player's Sources (`docs/stream-picker.md`): filter chips, the Best match, then each provider collapsed to its
/// best three streams with "Show all N" (a search field past 30). Rows are lazy, so thousands of streams stay smooth.
struct PlayerSourcesPanel: View {
    let model: PlayerModel

    @State private var selection = StreamPicker.Selection()
    @State private var groupState = StreamGroupState()

    var body: some View {
        let streams = model.streams
        let factsByURL = Dictionary(
            streams.map { ($0.stream.url, facts($0.stream)) },
            uniquingKeysWith: { first, _ in first }
        )
        let facts = { (ranked: RankedStream) in factsByURL[ranked.stream.url] ?? self.facts(ranked.stream) }
        let facets = StreamPicker.facets(Array(factsByURL.values))
        let groups = StreamPicker.groups(streams) { StreamPicker.provider($0.stream.label) }
        LazyVStack(spacing: 8) {
            if model.availableKinds.count > 1 {
                PlayerKindPicker(model: model)
            }
            if !facets.isEmpty {
                StreamFilterBar(facets: facets, selection: $selection, onDark: true)
            }
            if streams.count > StreamPicker.previewCount,
               let best = StreamPicker.bestMatch(streams.filter(\.supported), facts: facts, selection: selection) {
                PlayerSectionHeader(title: "Best match · \(StreamPicker.provider(best.stream.label))")
                row(best)
            }
            ForEach(groups, id: \.name) { group in
                let expanded = groupState.isExpanded(group.name)
                let visible = StreamPicker.visible(
                    group.items,
                    facts: facts,
                    selection: selection,
                    expanded: expanded,
                    query: groupState.query(group.name)
                )
                PlayerSectionHeader(
                    title: groups.count > 1 ? group.name : "Streams",
                    source: WatchSourceInfo.match(provider: group.name, in: model.session.knownSources)
                )
                if visible.searchable, expanded {
                    StreamGroupSearch(query: Binding(
                        get: { groupState.query(group.name) },
                        set: { groupState.queries[group.name] = $0 }
                    ), onDark: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }
                ForEach(rows(visible.rows, all: group.items, expanded: expanded), id: \.stream.url) { ranked in
                    row(ranked)
                }
                if visible.filteredOut {
                    Text("None of its \(group.items.count) streams match the filters")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                }
                if visible.canExpand {
                    StreamGroupToggle(expanded: expanded, count: visible.matching, onDark: true) {
                        groupState.toggle(group.name)
                    }
                    .padding(.vertical, 4)
                }
            }
            if model.searchingMore {
                HStack(spacing: 8) {
                    ProgressView().tint(.white).controlSize(.small)
                    Text("Still searching other sources…")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            } else if model.streams.isEmpty {
                Text("No streams yet.").foregroundStyle(.white.opacity(0.7)).padding(.top, 20)
            }
            if let sourceSwitch = model.session.sourceSwitch {
                PlayerSectionHeader(title: "Switch source for this show")
                ForEach(sourceSwitch.choices, id: \.key) { choice in
                    PlayerChoiceRow(
                        title: choice.name,
                        detail: model.switchingSource == choice.key ? "Switching…" : nil,
                        selected: choice.key == sourceSwitch.current,
                        kind: choice.kind,
                        iconURL: choice.iconURL
                    ) { model.switchSource(choice.key) }
                }
            }
        }
        .padding(.top, 8)
        .task {
            await WatchSourceIconCache.prefetch(
                model.session.knownSources.map(\.iconURL) + (model.session.sourceSwitch?.choices.map(\.iconURL) ?? [])
            )
        }
    }

    /// A collapsed group keeps the playing stream in view.
    private func rows(_ visible: [RankedStream], all: [RankedStream], expanded: Bool) -> [RankedStream] {
        guard !expanded, let playing = all.first(where: isPlaying), !visible.contains(playing) else { return visible }
        return visible + [playing]
    }

    private func isPlaying(_ ranked: RankedStream) -> Bool {
        ranked.stream == model.activeStream || ranked.stream.url == model.activeOfferURL
    }

    private func facts(_ stream: MediaStream) -> StreamPicker.Facts {
        if let torrent = TorrentStreaming.shared.torrent(for: stream.url) {
            return StreamPicker.facts(.torrent(torrent), anime: true)
        }
        if let torrent = TorBoxService.shared.torrent(for: stream.url) {
            return StreamPicker.facts(.torbox(torrent), anime: true)
        }
        if let torrent = RealDebridService.shared.torrent(for: stream.url) {
            return StreamPicker.facts(.realDebrid(torrent), anime: true)
        }
        return StreamPicker.facts(stream, text: [], anime: true)
    }

    @ViewBuilder
    private func row(_ ranked: RankedStream) -> some View {
        let stream = ranked.stream
        if ranked.supported {
            PlayerChoiceRow(
                title: stream.label ?? URL(string: stream.url)?.host() ?? "Stream",
                detail: detail(ranked),
                selected: isPlaying(ranked)
            ) { model.select(stream) }
        } else {
            PlayerExternalMenu(model: model, stream: stream) {
                PlayerChoiceRow(
                    title: stream.label ?? URL(string: stream.url)?.host() ?? "Stream",
                    detail: detail(ranked) + (ExternalPlayer.canHandOver(stream)
                        ? " · open in another app" : " · needs headers"),
                    selected: false
                ) {}
                    .allowsHitTesting(false)
            }
            .opacity(ExternalPlayer.canHandOver(stream) ? 0.8 : 0.45)
        }
    }

    private func detail(_ ranked: RankedStream) -> String {
        let stream = ranked.stream
        // A torrent: its release, size and seeders, as in the source picker.
        if let torrent = TorrentStreaming.shared.torrent(for: stream.url) {
            var line = "P2P · " + torrent.detailLine
            if model.triedStreams.contains(stream.url), stream != model.activeStream,
               stream.url != model.activeOfferURL {
                line += " · failed"
            }
            return line
        }
        // A torrent TorBox has cached: "TB ⚡", its release and size.
        if let torrent = TorBoxService.shared.torrent(for: stream.url) {
            var line = TorBoxStreams.detailLine(torrent)
            if model.triedStreams.contains(stream.url), stream != model.activeStream,
               stream.url != model.activeOfferURL {
                line += " · failed"
            }
            return line
        }
        // A torrent Real-Debrid has cached: "RD ⚡", its release and size.
        if let torrent = RealDebridService.shared.torrent(for: stream.url) {
            var line = RealDebridStreams.detailLine(torrent)
            if model.triedStreams.contains(stream.url), stream != model.activeStream,
               stream.url != model.activeOfferURL {
                line += " · failed"
            }
            return line
        }
        var parts = [
            stream.kind == .unknown ? nil : stream.kind.title,
            stream.quality,
            stream.container.rawValue.uppercased(),
        ]
        if model.triedStreams.contains(stream.url), stream != model.activeStream {
            parts.append("failed")
        }
        if stream == model.activeStream, model.engineKind == .mpv {
            parts.append("mpv")
        }
        if let lang = stream.audioLang {
            parts.insert(MediaLanguage.displayName(lang), at: 1)
        }
        return parts.compactMap(\.self).joined(separator: " · ")
    }
}

/// Sub / Dub / Raw, switching at the current position.
struct PlayerKindPicker: View {
    let model: PlayerModel

    var body: some View {
        Picker("Version", selection: Binding(
            get: { model.currentKind },
            set: { kind in Task { await model.switchKind(to: kind) } }
        )) {
            ForEach(model.availableKinds, id: \.self) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("player.kind")
    }
}

/// "Open in VLC / Infuse / Outplayer" for a stream AVPlayer can't play (MKV).
struct PlayerExternalMenu<Label: View>: View {
    let model: PlayerModel
    let stream: MediaStream
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            if ExternalPlayer.canHandOver(stream) {
                ForEach(ExternalPlayer.allCases) { player in
                    Button("Open in \(player.title)", systemImage: "arrow.up.forward.app") {
                        model.openExternally(stream, in: player)
                    }
                }
            } else {
                Text("This stream needs request headers, which other apps can't send.")
            }
        } label: {
            label()
        }
        .accessibilityHint("Opens the stream in another player")
    }
}
