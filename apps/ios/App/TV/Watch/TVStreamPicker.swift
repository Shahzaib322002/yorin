import MediaCore
import SwiftUI

/// Which groups are expanded and what each one's search says.
struct TVGroupState {
    var expanded: Set<String> = []
    var queries: [String: String] = [:]
}

/// What Where to watch hands back: the picked stream first, every other stream after it for failover.
struct TVStreamChoice {
    var streams: [MediaStream]
    var provider: String?
}

/// The stream picker panel (`docs/stream-picker.md`, TV variant; `docs/design/apple-tv-screens.md` §6): 760 pt from
/// the right edge. Filter chips, Play best and Continue with, Best match, then provider groups that grow as providers
/// answer (each collapsed to its best three, Show all N), a row per provider still searching or failed (Retry), and the
/// no-streams state. Ranking and filtering are `MediaCore.StreamPicker`; nothing here ranks.
struct TVStreamPicker: View {
    let title: String
    let subtitle: String
    let lookup: StreamLookup
    var anime = false
    /// The provider the title last played on.
    var remembered: String?
    let onPick: (TVStreamChoice) -> Void
    let onPlayBest: () -> Void
    let close: () -> Void

    @State private var selection = StreamPicker.Selection()
    @State private var groups = TVGroupState()

    private var groupsList: [StremioAddonGroup] {
        StremioStreamGroups.groups(playable: lookup.result.playable, torrents: [], torbox: [])
    }

    private var allStreams: [MediaStream] {
        lookup.result.streams
    }

    var body: some View {
        let list = groupsList
        let picks = list.flatMap { group in group.picks.map { (group: group.name, pick: $0) } }
        let facts = { (pick: StremioPick) in StreamPicker.facts(pick, anime: anime) }
        let facets = StreamPicker.facets(picks.map { facts($0.pick) })
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollViewReader { _ in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: TVTheme.space2) {
                        if !facets.isEmpty {
                            chips(facets).id("filters")
                        }
                        quickStart(hasStreams: !picks.isEmpty)
                        if let best = StreamPicker.bestMatch(
                            picks.filter { !$0.pick.isTorrent },
                            facts: { facts($0.pick) },
                            selection: selection
                        ) {
                            bestMatch(best)
                        }
                        ForEach(list, id: \.name) { group in
                            groupView(group, facts: facts)
                        }
                        statusRows(isEmpty: picks.isEmpty)
                    }
                    .padding(.vertical, TVTheme.space2)
                    .padding(.bottom, TVTheme.safeVertical)
                }
            }
        }
        .padding(.horizontal, TVTheme.space4)
        .padding(.top, TVTheme.safeVertical)
        .frame(width: 760)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(TVTheme.surface)
        .shadow(color: .black.opacity(0.6), radius: 40, x: -12)
        .onExitCommand(perform: close)
        .focusSection()
        .task { lookup.start() }
    }

    // MARK: Header and chips

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text).lineLimit(1)
            Text(subtitle).font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary).lineLimit(1)
            if let line = lookup.pendingLine {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(line).font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary).lineLimit(1)
                }
                .padding(.top, 6)
            }
        }
        .padding(.bottom, TVTheme.space2)
    }

    private func chips(_ facets: StreamPicker.Facets) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: TVTheme.space2) {
                ForEach(facets.qualities, id: \.self) { value in
                    chip(value.rawValue, on: selection.qualities.contains(value)) {
                        selection.qualities.formSymmetricDifference([value])
                    }
                }
                ForEach(facets.versions, id: \.self) { value in
                    chip(value.rawValue, on: selection.versions.contains(value)) {
                        selection.versions.formSymmetricDifference([value])
                    }
                }
                ForEach(facets.kinds, id: \.self) { value in
                    chip(value.rawValue, on: selection.kinds.contains(value)) {
                        selection.kinds.formSymmetricDifference([value])
                    }
                }
                ForEach(facets.languages, id: \.self) { value in
                    chip(value, on: selection.languages.contains(value)) {
                        selection.languages.formSymmetricDifference([value])
                    }
                }
                if !selection.isEmpty {
                    chip("Clear", on: false) { selection = .init() }
                }
            }
            .padding(.vertical, TVTheme.space2)
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, on: Bool, toggle: @escaping () -> Void) -> some View {
        TVChip(title: title, selected: on, id: "picker.chip.\(title)", action: toggle)
    }

    // MARK: Quick start and best match

    @ViewBuilder
    private func quickStart(hasStreams: Bool) -> some View {
        if hasStreams || lookup.isFinished == false {
            if let remembered {
                row(
                    id: "picker.continue",
                    title: "Continue with \(remembered)",
                    detail: "The source you last watched this title on",
                    image: "arrow.uturn.forward.circle.fill"
                ) {
                    if let stream = allStreams
                        .first(where: { StreamProvider.matches($0.label, provider: remembered) }) {
                        onPick(TVStreamChoice(
                            streams: [stream] + allStreams.filter { $0 != stream },
                            provider: remembered
                        ))
                    } else {
                        onPlayBest()
                    }
                }
            }
            row(
                id: "picker.playBest",
                title: "Play best",
                detail: "The best stream from your sources",
                image: "play.circle.fill",
                action: onPlayBest
            )
        }
    }

    private func bestMatch(_ best: (group: String, pick: StremioPick)) -> some View {
        Button { choose(best.pick, in: best.group) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Best match · \(best.group)")
                    .font(TVTheme.Fonts.captionMedium).foregroundStyle(TVTheme.accent)
                pickLabel(best.pick)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(TVPickerRowStyle())
        .tvFocusable("picker.best")
    }

    // MARK: Groups

    private func groupView(
        _ group: StremioAddonGroup,
        facts: @escaping (StremioPick) -> StreamPicker.Facts
    ) -> some View {
        let expanded = groups.expanded.contains(group.name)
        let visible = StreamPicker.visible(
            group.picks, facts: facts, selection: selection, expanded: expanded, query: groups.queries[group.name] ?? ""
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(group.name).font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.text).lineLimit(1)
                Spacer()
                Text(group.qualities).font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary).lineLimit(1)
            }
            .padding(.top, TVTheme.space2)
            if visible.searchable, expanded {
                TextField("Search these streams", text: Binding(
                    get: { groups.queries[group.name] ?? "" },
                    set: { groups.queries[group.name] = $0 }
                ))
                .font(TVTheme.Fonts.caption)
            }
            ForEach(Array(visible.rows.enumerated()), id: \.offset) { index, pick in
                Button { choose(pick, in: group.name) } label: {
                    pickLabel(pick).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(TVPickerRowStyle())
                .tvFocusable("picker.\(group.name).\(index)")
            }
            if visible.filteredOut {
                Text("None of its \(group.picks.count) streams match the filters")
                    .font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
            }
            if visible.canExpand {
                Button(expanded ? "Show fewer" : "Show all \(visible.matching)") {
                    groups.expanded.formSymmetricDifference([group.name])
                }
                .buttonStyle(TVPickerRowStyle())
                .tvFocusable("picker.\(group.name).toggle")
            }
        }
    }

    private func pickLabel(_ pick: StremioPick) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(pick.quality ?? "Auto").font(TVTheme.Fonts.bodyMedium)
                if case let .web(web) = pick, anime, web.stream.kind == .sub || web.stream.kind == .dub {
                    Text(SubDubChoice.title(web.stream.kind))
                        .font(TVTheme.Fonts.caption)
                        .padding(.horizontal, 8)
                        .background(Color.primary.opacity(0.12), in: Capsule())
                }
            }
            if case let .web(web) = pick, let line = web.detailLine {
                Text(line).font(TVTheme.Fonts.caption).opacity(0.7).lineLimit(2)
            }
        }
    }

    // MARK: Providers

    @ViewBuilder
    private func statusRows(isEmpty: Bool) -> some View {
        let waiting = lookup.rows.filter { $0.state == .searching || lookup.failures.map(\.id).contains($0.id) }
        ForEach(waiting) { row in
            HStack(spacing: 14) {
                Text(row.name).font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.text).lineLimit(1)
                Spacer()
                switch row.state {
                case .searching:
                    ProgressView()
                case .timedOut:
                    Text("Timed out").font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
                    retry(row)
                case let .failed(why):
                    Text(why).font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary).lineLimit(1)
                    if why != "Needs a phone" {
                        retry(row)
                    }
                case .answered:
                    EmptyView()
                }
            }
            .padding(.vertical, 6)
        }
        let empty = lookup.rows.filter {
            if case let .answered(answer) = $0.state {
                answer.isEmpty
            } else {
                false
            }
        }
        if !empty.isEmpty, lookup.isFinished {
            Text("No streams from \(empty.map(\.name).joined(separator: ", "))")
                .font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
        }
        if lookup.isFinished, isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "play.slash").font(.system(size: 64)).foregroundStyle(TVTheme.secondary)
                Text("No streams").font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
                Text(lookup.rows.isEmpty
                    ? "Add a Stremio add-on or a video source from your iPhone to find streams."
                    : "None of your add-ons or sources has a stream for this.")
                    .font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, TVTheme.space4)
        }
    }

    private func retry(_ row: StreamLookup.Row) -> some View {
        Button("Retry") { lookup.retry(row.id) }
            .buttonStyle(TVChipStyle(selected: false))
            .tvFocusable("picker.retry.\(row.id)")
    }

    // MARK: Actions

    private func choose(_ pick: StremioPick, in provider: String) {
        guard case let .web(web) = pick else { return }
        onPick(TVStreamChoice(streams: [web.stream] + allStreams.filter { $0 != web.stream }, provider: provider))
    }

    private func row(
        id: String,
        title: String,
        detail: String,
        image: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: image).font(.system(size: 36)).foregroundStyle(TVTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(TVTheme.Fonts.bodyMedium)
                    Text(detail).font(TVTheme.Fonts.caption).opacity(0.7)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(TVPickerRowStyle())
        .tvFocusable(id)
    }
}

/// A picker row: a quiet plate that turns white while focused.
struct TVPickerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleContent(configuration: configuration)
    }

    private struct StyleContent: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : TVTheme.text)
                .padding(.horizontal, TVTheme.space2)
                .padding(.vertical, 14)
                .background(
                    focused ? Color.white.opacity(0.96) : TVTheme.raised.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 16)
                )
                .scaleEffect(focused ? 1.02 : 1)
                .animation(.easeOut(duration: 0.16), value: focused)
        }
    }
}
