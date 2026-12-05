import MangaData
import MediaCore
import SwiftUI

/// "Local files": the videos in `Documents/local/videos`, on this device. Search, import (files are moved here,
/// so no second copy), play in the normal player, or open a file's details page to add it to the library.
/// Mirrors `ShareFolderView`; unlike a shared folder there is nothing to browse into — subfolders are not listed.
struct LocalVideosView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var entries: [ShareEntry] = []
    @State private var query = ""
    @State private var starting: String?
    @State private var playback: PresentedPlayback?
    @State private var playbackError: String?
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        List {
            let shown = ShareListing.search(entries, query)
            Section {
                if shown.isEmpty {
                    Text(query.isEmpty ? "No videos here yet." : "Nothing here matches “\(query)”.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(shown) { entry in
                    fileRow(entry)
                }
            } footer: {
                Text("Videos in Documents/local/videos, on this device — the Files app shows the folder as "
                    + "On My iPhone → Yorin → local → videos. Imported files are moved here.")
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Local files")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search these videos")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    importing = true
                } label: {
                    Label("Import", systemImage: "plus")
                }
                .accessibilityIdentifier("localVideos.import")
            }
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: LocalVideos.contentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case let .success(urls): importFiles(urls)
            case let .failure(failure): importError = failure.localizedDescription
            }
        }
        .task { entries = LocalVideos.entries() }
        .refreshable { entries = LocalVideos.entries() }
        .mediaPlayback($playback)
        .alert(
            "Couldn't play this file",
            isPresented: Binding { playbackError != nil } set: {
                if !$0 {
                    playbackError = nil
                }
            }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(playbackError ?? "")
        }
        .alert(
            "Couldn't import",
            isPresented: Binding { importError != nil } set: {
                if !$0 {
                    importError = nil
                }
            }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private func fileRow(_ entry: ShareEntry) -> some View {
        HStack(spacing: 12) {
            Button {
                play(entry)
            } label: {
                HStack(spacing: 12) {
                    Group {
                        if starting == entry.path {
                            ProgressView()
                        } else {
                            Image(systemName: "play.rectangle.fill").foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).lineLimit(1)
                        Text(details(entry))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(starting != nil)
            .contextMenu {
                Button("Add to library", systemImage: "heart") {
                    Task { await ServerLibraryAdder.add(target(entry), app: app) }
                }
            }
            NavigationLink(value: Route.mediaDetail(target(entry))) {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel("Details")
        }
    }

    private func details(_ entry: ShareEntry) -> String {
        var parts = [entry.name]
        if let size = entry.size {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        if !entry.subtitles.isEmpty {
            parts.append(entry.subtitles.count == 1 ? "1 subtitle" : "\(entry.subtitles.count) subtitles")
        }
        return parts.joined(separator: " · ")
    }

    private func target(_ entry: ShareEntry) -> MediaTarget {
        MediaTarget(sourceID: LocalVideos.sourceID, url: entry.path, title: entry.title, coverURL: nil, kind: .movie)
    }

    /// Stores the file as a title (once), then plays it from where it was left.
    private func play(_ entry: ShareEntry) {
        starting = entry.path
        Task {
            defer { starting = nil }
            let model = MediaDetailModel(target: target(entry))
            await model.loadLocalVideo(app: app)
            do {
                if let failure = model.error {
                    throw LocalVideosError(message: failure)
                }
                playback = try await model.session(app: app, episode: nil, incognito: preferences.incognitoMode)
            } catch {
                Haptics.play(.failure)
                playbackError = error.localizedDescription
            }
        }
    }

    /// Moves each picked file into the folder (security-scoped access held while it runs, as the manga
    /// import does), then lists again. One failure stops the rest, with the reason.
    private func importFiles(_ urls: [URL]) {
        Task {
            do {
                for url in urls {
                    _ = try LocalImport.withAccess(url) { try LocalVideos.importFile(from: url) }
                }
                entries = LocalVideos.entries()
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}

/// The "Local files" row in Sources › Your servers & folders.
struct LocalVideosSection: View {
    @State private var count: Int?

    var body: some View {
        Section {
            NavigationLink {
                LocalVideosView()
            } label: {
                HStack(spacing: 12) {
                    SettingsIcon(systemImage: "folder.fill", color: .teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local files")
                        Text(count.map { "\($0) video\($0 == 1 ? "" : "s") on this device" }
                            ?? "Videos on this device")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Local files")
        } footer: {
            Text("Play the videos in Documents/local/videos. Imported files are moved into the folder.")
        }
        .themedRows()
        .task { count = LocalVideos.entries().count }
    }
}

private struct LocalVideosError: LocalizedError {
    let message: String

    var errorDescription: String? {
        message
    }
}
