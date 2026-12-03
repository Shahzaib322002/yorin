import MediaCore
import SwiftUI

/// The two-step source picker for add-on streams. Step one lists the add-ons (each with its qualities); an add-on
/// with one stream plays on tap, otherwise step two lists its streams best quality first (title = quality, subtitle
/// = the add-on's own line). Under the add-ons: "Trailers and links", then the quiet hidden-torrents line.
struct StremioStreamPicker: View {
    let title: String
    /// The title's library url, to remember the add-on picked for it.
    let entryURL: String?
    let load: () async -> StremioStreamResult
    /// Anime: each stream shows its Sub/Dub (read from the release text).
    var showsKind = false
    let onPick: ([MediaStream]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var result: StremioStreamResult?

    var body: some View {
        List {
            if let result {
                let groups = Self.groups(result.playable)
                if !groups.isEmpty {
                    Section {
                        ForEach(groups, id: \.name) { group in
                            addonRow(group, all: result.streams)
                        }
                    }
                    .themedRows()
                }
                if !result.trailers.isEmpty || !result.externalLinks.isEmpty {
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
                if groups.isEmpty, result.trailers.isEmpty, result.externalLinks.isEmpty {
                    ContentUnavailableView(
                        "No streams",
                        systemImage: "play.slash",
                        description: Text(
                            "None of your add-ons has a stream for this. Add a stream add-on in Extensions & Add-ons."
                        )
                    )
                    .listRowBackground(Color.clear)
                }
                if let hidden = StremioStreams.hiddenTorrentsText(result.hiddenTorrents) {
                    Section {} footer: {
                        Text(hidden)
                    }
                }
            }
        }
        .themedBackground()
        .overlay {
            if result == nil {
                ProgressView("Asking your add-ons…")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if result == nil {
                result = await load()
            }
        }
    }

    struct AddonGroup {
        let name: String
        let streams: [StremioPlayable]

        var qualities: String {
            var seen: [String] = []
            for quality in streams.compactMap(\.stream.quality) where !seen.contains(quality) {
                seen.append(quality)
            }
            return seen.isEmpty ? "\(streams.count) streams" : seen.joined(separator: " · ")
        }
    }

    /// The playable streams by add-on, in add-on order.
    static func groups(_ playable: [StremioPlayable]) -> [AddonGroup] {
        var names: [String] = []
        var byName: [String: [StremioPlayable]] = [:]
        for item in playable {
            let name = item.addonName ?? "Add-on"
            if byName[name] == nil {
                names.append(name)
            }
            byName[name, default: []].append(item)
        }
        return names.map { name in
            let sorted = (byName[name] ?? []).sorted {
                (StreamRanker.qualityHeight($0.stream.quality) ?? 0) >
                    (StreamRanker.qualityHeight($1.stream.quality) ?? 0)
            }
            return AddonGroup(name: name, streams: sorted)
        }
    }

    @ViewBuilder
    private func addonRow(_ group: AddonGroup, all: [MediaStream]) -> some View {
        if group.streams.count == 1, let only = group.streams.first {
            Button {
                pick(only, addon: group.name, all: all)
            } label: {
                addonLabel(group)
            }
            .foregroundStyle(.primary)
        } else {
            NavigationLink {
                List {
                    ForEach(Array(group.streams.enumerated()), id: \.offset) { _, item in
                        Button {
                            pick(item, addon: group.name, all: all)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.stream.quality ?? "Auto").foregroundStyle(.primary)
                                    if showsKind, item.stream.kind == .sub || item.stream.kind == .dub {
                                        Text(SubDubChoice.title(item.stream.kind))
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.primary.opacity(0.08), in: Capsule())
                                    }
                                }
                                if let line = item.detailLine {
                                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                        .disabled(item.stream.container == .mkv && !PlayerSettings.shared.engine.supportsMKV)
                    }
                    .themedRows()
                }
                .themedBackground()
                .navigationTitle(group.name)
            } label: {
                addonLabel(group)
            }
        }
    }

    private func addonLabel(_ group: AddonGroup) -> some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: "puzzlepiece.extension.fill", color: .purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                Text(group.qualities).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func pick(_ item: StremioPlayable, addon: String, all: [MediaStream]) {
        Haptics.play(.press)
        if let entryURL {
            app.media.stremio.remember(addonName: addon, for: entryURL)
        }
        onPick([item.stream] + all.filter { $0 != item.stream })
    }
}
