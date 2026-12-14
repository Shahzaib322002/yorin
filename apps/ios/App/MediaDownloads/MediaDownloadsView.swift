import MangaData
import MediaCore
import SwiftUI

/// Video downloads, laid out like the manga download manager: a count pill in the title, "Downloading" first
/// (title, episode, status line, progress bar, menu), then "On this device" grouped by title, each with a dot in the
/// kind's accent, the space it takes and a delete-all button. Tapping a downloaded episode plays it.
struct MediaDownloadsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @State private var confirmRemoveAll = false
    @State private var deletingTitle: Int64?
    @State private var playback: PresentedPlayback?
    @State private var error: String?

    private var center: MediaDownloadCenter {
        .shared
    }

    var body: some View {
        let active = center.active
        let groups = center.bytesByTitle
        List {
            ForEach(center.batchSummaries) { summary in
                Section {
                    BatchSummaryRow(summary: summary)
                } header: {
                    Text("Bulk download")
                }
                .themedRows()
            }
            if !active.isEmpty {
                Section {
                    ForEach(active) { item in
                        ActiveDownloadRow(item: item)
                    }
                } header: {
                    HStack {
                        Text("Downloading")
                        Spacer()
                        Button(center.queue.pausedAll ? "Resume all" : "Pause all") {
                            Haptics.play(.toggle)
                            if center.queue.pausedAll {
                                center.resumeAll()
                            } else {
                                center.pauseAll()
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .textCase(nil)
                    }
                }
                .themedRows()
            }
            ForEach(groups, id: \.mediaID) { group in
                Section {
                    ForEach(center.downloaded.filter { $0.mediaID == group.mediaID }
                        .sorted { ($0.season ?? 0, $0.episodeNumber) < ($1.season ?? 0, $1.episodeNumber) }) { item in
                            Button {
                                play(item)
                            } label: {
                                DownloadedEpisodeRow(item: item)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { center.delete(item.id) }
                            }
                            .contextMenu {
                                Button("Play", systemImage: "play.fill") { play(item) }
                                Button("Delete download", systemImage: "trash", role: .destructive) {
                                    center.delete(item.id)
                                }
                            }
                        }
                } header: {
                    TitleHeader(
                        title: TitleAliases.shared.display(
                            group.title,
                            kind: TitleAliases.kind(MediaKind(rawValue: group.kind) ?? .anime)
                        ),
                        kind: ShowKind(kind: MediaKind(rawValue: group.kind) ?? .anime),
                        bytes: group.bytes
                    ) {
                        deletingTitle = group.mediaID
                    }
                }
                .themedRows()
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .overlay {
            if center.items.isEmpty {
                ContentUnavailableView(
                    "No video downloads",
                    systemImage: "arrow.down.circle",
                    description: Text("Episodes and movies you download from their page appear here.")
                )
            }
        }
        .navigationTitle("Video downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Text("Video downloads").font(.headline)
                    if !center.items.isEmpty {
                        Text("\(center.items.count)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(palette.onPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.primary, in: Capsule())
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    NavigationLink {
                        MediaStorageSettingsView()
                    } label: {
                        Label("Downloads and storage", systemImage: "gearshape")
                    }
                    Button("Remove all downloads", systemImage: "trash", role: .destructive) {
                        confirmRemoveAll = true
                    }
                    .disabled(center.items.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Download options")
            }
        }
        .confirmationDialog(
            "Remove all video downloads?",
            isPresented: $confirmRemoveAll,
            titleVisibility: .visible
        ) {
            Button("Remove \(formattedSize(center.totalBytes))", role: .destructive) {
                withAnimation { center.removeAll() }
            }
        } message: {
            Text("Unfinished downloads are cancelled too.")
        }
        .confirmationDialog(
            "Delete every download of this title?",
            isPresented: Binding { deletingTitle != nil } set: {
                if !$0 {
                    deletingTitle = nil
                }
            },
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let id = deletingTitle {
                    withAnimation { center.delete(mediaID: id) }
                }
            }
        }
        .alert("Couldn't play", isPresented: Binding { error != nil } set: {
            if !$0 {
                error = nil
            }
        }) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .mediaPlayback($playback)
    }

    private func play(_ item: MediaDownloadItem) {
        Haptics.play(.press)
        Task {
            do {
                playback = try await MediaPlaybackBuilder.playDownloaded(
                    item,
                    app: app,
                    incognito: preferences.incognitoMode
                )
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// One catalog bulk download's standing: progress, what is still on its way or failed, retry and dismiss.
/// The individual downloads are listed under "Downloading" and "On this device" as usual.
private struct BatchSummaryRow: View {
    let summary: DownloadBatchSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(summary.title ?? "Bulk download")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(summary.downloaded)/\(summary.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(summary.downloaded), total: Double(max(1, summary.total)))
            Text(statusLine)
                .font(.caption)
                .foregroundStyle(summary.failed > 0 ? Color.red : Color.secondary)
            HStack(spacing: 16) {
                if summary.failed > 0 {
                    Button("Retry failed") {
                        Haptics.play(.press)
                        MediaDownloadCenter.shared.retryFailed(batchID: summary.id)
                    }
                }
                Spacer()
                Button("Dismiss") {
                    Haptics.play(.press)
                    MediaDownloadCenter.shared.dismissBatch(summary.id)
                }
                .foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private var statusLine: String {
        var parts: [String] = []
        if summary.active > 0 {
            parts.append("\(summary.active) downloading or queued")
        }
        if summary.paused > 0 {
            parts.append("\(summary.paused) paused")
        }
        if summary.failed > 0 {
            parts.append("\(summary.failed) failed")
        }
        if parts.isEmpty {
            return summary.downloaded == summary.total ? "All downloaded" : "Finished"
        }
        return parts.joined(separator: " · ")
    }
}

/// A title's header in "On this device": a dot in the kind's accent, the name, the space and delete all.
private struct TitleHeader: View {
    let title: String
    let kind: ShowKind
    let bytes: Int64
    let deleteAll: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(kind.accent).frame(width: 8, height: 8)
            Text(title).lineLimit(1)
            Spacer()
            Text(formattedSize(bytes)).monospacedDigit()
            Button(action: deleteAll) {
                Image(systemName: "trash").font(.footnote)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete all downloads of \(title)")
        }
        .textCase(nil)
        .font(.footnote.weight(.semibold))
    }
}

/// A download on its way: art, title, episode, status line, progress bar and the phase's menu.
private struct ActiveDownloadRow: View {
    let item: MediaDownloadItem

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            MediaStill(url: item.artworkURL, seed: item.mediaTitle, cornerRadius: 6)
                .frame(width: 72)
                .overlay(alignment: .topLeading) {
                    Circle().fill(item.kind.accent).frame(width: 7, height: 7).padding(5)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.mediaTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                if item.episodeTitle != item.mediaTitle {
                    Text(item.episodeTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(MediaDownloadCenter.shared.statusText(for: item))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(item.phase == .failed ? Color.red : Color.secondary)
                    .lineLimit(2)
                if item.phase == .downloading || item.phase == .paused {
                    ProgressView(value: item.progress)
                        .tint(item.phase == .paused ? .secondary : item.kind.accent)
                }
            }
            Spacer(minLength: 4)
            Menu {
                MediaDownloadActions(item: item)
            } label: {
                MediaDownloadGlyph(item: item)
                    .environment(\.palette, item.kind.palette(palette))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Download actions")
        }
        .padding(.vertical, 2)
    }
}

/// A downloaded episode: still, episode line and size.
private struct DownloadedEpisodeRow: View {
    let item: MediaDownloadItem

    var body: some View {
        HStack(spacing: 12) {
            MediaStill(url: item.artworkURL, seed: item.mediaTitle, cornerRadius: 6)
                .frame(width: 72)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.episodeTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text([item.quality, formattedSize(item.bytes)].compactMap(\.self).joined(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(item.kind.accent)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

@MainActor
extension MediaPlaybackBuilder {
    /// Plays a downloaded episode from the Downloads screen: the copy plays first; the source (when installed) is
    /// only the fallback, so this works offline.
    static func playDownloaded(_ item: MediaDownloadItem, app: AppModel, incognito: Bool) async throws
        -> PresentedPlayback {
        let database = app.database
        guard let media = try await database.media(id: item.mediaID) else { throw MediaPlaybackError.noEpisodes }
        let records = try await database.episodes(mediaID: item.mediaID)
        let streams: StreamLoader = if media.sourceID == MediaRecord.stremioSourceID {
            MediaDetailModel.stremioLoader(hub: app.media.stremio, entryURL: media.url)
        } else if let client = try? app.media.jellyfin.client(media.sourceID) {
            JellyfinHub.loader(client: client, reporter: nil)
        } else if let browser = try? app.media.shares.browser(media.sourceID) {
            ShareHub.loader(browser)
        } else if let host = await app.media.host(for: media.sourceID) {
            loader(host: host, sourceID: media.sourceID)
        } else {
            { _, _ in [] }
        }
        let options = Options(
            startEpisodeID: item.episodeID,
            preferredKind: item.category.map { StreamKind(raw: $0) },
            incognito: incognito
        )
        var session = try session(
            media: media,
            episodes: records,
            options: options,
            store: MediaPlaybackStore(database: database),
            loader: streams
        )
        if media.sourceID == MediaRecord.stremioSourceID {
            session.imdbID = StremioLibrary.imdbID(fromURL: media.url)
        }
        session.playsAsMovie = media.kind == .movie || item.episodeTitle == item.mediaTitle
        session = withOffline(session, app: app)
        return PresentedPlayback(session: withTracking(withLibraryRefresh(session), app: app))
    }
}
