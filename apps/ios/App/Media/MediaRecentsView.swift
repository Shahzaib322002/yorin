import MangaData
import SwiftUI

/// Recents in a media mode. History: a Continue watching hero, then watch history by day (16:9 still, progress,
/// time left). Updates: upcoming episodes with countdowns, then new episodes a library refresh found, by day.
struct MediaRecentsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case history = "History"
        case updates = "Updates"

        var id: String {
            rawValue
        }
    }

    let mode: MediaMode

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var page: Page = .history
    @State private var history: [MediaHistoryItem] = []
    @State private var updates: [MediaUpdateItem] = []
    @State private var upcoming: [MediaAiring] = []
    @State private var updatesLoaded = false
    @State private var loaded = false
    @State private var playback: PresentedPlayback?
    @State private var error: String?
    private var store = MediaModeStore.shared

    init(mode: MediaMode, page: Page = .history) {
        self.mode = mode
        var start = page
        #if DEBUG
            if MediaDebugSeed.opensUpdates {
                start = .updates
            }
        #endif
        _page = State(initialValue: start)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Page", selection: $page) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                if page == .updates {
                    MediaUpdatesPage(
                        mode: mode,
                        updates: updates,
                        upcoming: upcoming,
                        loaded: updatesLoaded,
                        play: play
                    )
                } else if loaded, history.isEmpty {
                    ContentUnavailableView(
                        "Nothing watched yet",
                        systemImage: "clock",
                        description: Text("Episodes you watch show up here, with where you left off.")
                    )
                    .padding(.top, 40)
                } else {
                    if let hero = history.first(where: { $0.remainingMs > 0 }) {
                        heroCard(hero)
                    }
                    ForEach(MediaHistoryDays.group(history), id: \.day) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(MediaHistoryDays.title(group.day))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                                .padding(.horizontal, 16)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { item in
                                historyRow(item)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .themedBackground()
        .refreshable {
            if page == .updates {
                await MediaUpdateService.shared.refresh(app: app, preferences: preferences, trigger: .manual)
            }
            await load()
        }
        .task(id: store.libraryVersion) { await load() }
        .task(id: page) {
            if page == .updates {
                await loadUpdates()
            }
        }
        .mediaPlayback($playback)
        .alert("Couldn't play", isPresented: Binding { error != nil } set: {
            if !$0 {
                error = nil
            }
        }) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func load() async {
        history = await (try? app.database.recentMediaHistory(limit: 100, kinds: mode.kinds)) ?? []
        loaded = true
        if page == .updates {
            await loadUpdates()
        }
    }

    private func loadUpdates() async {
        let since = MediaUpdateDays.since()
        updates = await (try? app.database.mediaEpisodeUpdates(since: since, kinds: mode.kinds)) ?? []
        updatesLoaded = true
        upcoming = await MediaUpcomingStore.shared.upcoming(database: app.database, kinds: mode.kinds)
    }

    private func play(_ item: MediaUpdateItem) {
        Task {
            do {
                try await CardPlay.play(
                    item, app: app, incognito: preferences.incognitoMode, navigate: navigate
                ) { playback = $0 }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func heroCard(_ item: MediaHistoryItem) -> some View {
        Button {
            resume(item)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Continue watching").font(.title3.weight(.bold))
                ContinueWatchingCard(item: item, width: nil)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func historyRow(_ item: MediaHistoryItem) -> some View {
        Button {
            resume(item)
        } label: {
            MediaHistoryRow(item: item)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Details", systemImage: "info.circle") {
                navigate(.mediaDetail(item.target))
            }
            Button("Remove from history", systemImage: "trash", role: .destructive) {
                Task {
                    try? await app.database.removeMediaHistory(mediaID: item.media.id ?? 0)
                    store.libraryChanged()
                }
            }
        }
    }

    private func resume(_ item: MediaHistoryItem) {
        Task {
            do {
                try await CardPlay.resume(
                    item, app: app, incognito: preferences.incognitoMode, navigate: navigate
                ) { playback = $0 }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Watch history grouped by calendar day, newest first.
enum MediaHistoryDays {
    struct Group {
        let day: Date
        let items: [MediaHistoryItem]
    }

    static func group(_ items: [MediaHistoryItem], calendar: Calendar = .current) -> [Group] {
        let grouped = Dictionary(grouping: items) { item in
            calendar.startOfDay(for: Date(timeIntervalSince1970: Double(item.history.lastSeen) / 1000))
        }
        return grouped.keys.sorted(by: >).map { day in
            Group(day: day, items: grouped[day, default: []].sorted { $0.history.lastSeen > $1.history.lastSeen })
        }
    }

    static func title(_ day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) {
            return "Today"
        }
        if calendar.isDateInYesterday(day) {
            return "Yesterday"
        }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }
}

/// A watch history row: the 16:9 still with progress, title, "S1·E5 · 12m left" and the time.
struct MediaHistoryRow: View {
    let item: MediaHistoryItem

    var body: some View {
        HStack(spacing: 12) {
            MediaStill(
                url: item.episode.previewURL ?? item.media.thumbnailURL,
                seed: item.media.title,
                cornerRadius: 8
            )
            .frame(width: 128)
            .overlay(alignment: .bottom) {
                if item.episode.durationMs > 0, !item.episode.seen {
                    MediaProgressBar(
                        value: Double(item.episode.positionMs) / Double(item.episode.durationMs),
                        height: 3
                    )
                    .padding(.horizontal, 6)
                    .padding(.bottom, 5)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.media.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(MediaTimeText.caption(
                    kind: item.media.kind,
                    number: item.episode.episodeNumber,
                    season: item.episode.seasonNumber,
                    remainingMs: item.remainingMs
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                if item.episode.seen {
                    Label("Watched", systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(.green)
                }
            }
            Spacer()
            Text(Date(timeIntervalSince1970: Double(item.history.lastSeen) / 1000), style: .time)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }
}

extension MediaHistoryItem {
    var target: MediaTarget {
        MediaTarget(
            sourceID: media.sourceID,
            url: media.url,
            title: media.title,
            coverURL: media.thumbnailURL,
            kind: media.kind
        )
    }
}
