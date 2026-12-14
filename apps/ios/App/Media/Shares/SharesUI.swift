import MangaData
import MediaCore
import SwiftUI

/// A share's tile: a folder (WebDAV) or network-drive (SMB) glyph on the kind's colour.
struct ShareIcon: View {
    let kind: ShareKind
    var size: CGFloat = 36

    var body: some View {
        LibraryServerIcon(kind: LibraryServerKind(kind), size: size)
    }
}

/// A share row: icon, name, "WebDAV · host/path · user" (or the missing-password line in orange).
struct ShareRow: View {
    let share: ShareRecord
    var iconSize: CGFloat = 36

    @Environment(AppModel.self) private var app

    var body: some View {
        let ready = app.media.shares.hasPassword(share)
        HStack(spacing: 12) {
            ShareIcon(kind: share.kind, size: iconSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(share.name).lineLimit(1)
                Text(ready ? share.subtitle : "Password missing · add it again")
                    .font(.caption)
                    .foregroundStyle(ready ? .secondary : Color.orange)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 44)
    }
}

/// Extensions & Add-ons › Servers: the shared folders under the servers (swipe to remove, with a confirmation).
struct MediaSharesSection: View {
    @Environment(AppModel.self) private var app
    @State private var removing: ShareRecord?

    var body: some View {
        let hub = app.media.shares
        Section {
            if hub.shares.isEmpty {
                Text("Play the videos in a WebDAV or SMB shared folder on your NAS or computer.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(hub.shares) { share in
                NavigationLink(value: Route.mediaShare(sourceID: share.sourceID, path: "/")) {
                    ShareRow(share: share)
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { removing = share }
                }
                .contextMenu {
                    Button("Remove shared folder", systemImage: "trash", role: .destructive) { removing = share }
                }
            }
        } header: {
            Text("Shared folders")
        } footer: {
            Text("Yorin talks only to your share. Its password stays in the Keychain.")
        }
        .themedRows()
        .confirmationDialog(
            "Remove \(removing?.name ?? "shared folder")?",
            isPresented: Binding { removing != nil } set: {
                if !$0 {
                    removing = nil
                }
            },
            titleVisibility: .visible
        ) {
            Button("Remove shared folder", role: .destructive) {
                if let share = removing {
                    hub.remove(share)
                }
            }
        } message: {
            Text("Titles in your library stay.")
        }
    }
}

/// Browse › Sources (Movies & TV): the shared folders, each opening its top folder.
struct MediaSharesBrowseSection: View {
    @Environment(AppModel.self) private var app
    @Binding var removing: ServerRemovalTarget?

    var body: some View {
        let shares = app.media.shares.shares
        if !shares.isEmpty {
            Section("Shared folders") {
                ForEach(shares) { share in
                    NavigationLink(value: Route.mediaShare(sourceID: share.sourceID, path: "/")) {
                        ShareRow(share: share, iconSize: 32)
                    }
                    .removeServerMenu(
                        ServerRemovalTarget(kind: .share(share.sourceID), name: share.name),
                        request: $removing
                    )
                }
            }
            .themedRows()
        }
    }
}

/// One folder of a share: its folders, then its video files (title, file name, size, subtitles), with a search of
/// this folder. A video plays straight away and lands in Continue watching as its own title; the info button opens
/// its page.
struct ShareFolderView: View {
    let sourceID: Int64
    let path: String

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ShareEntry]?
    @State private var error: String?
    @State private var query = ""
    @State private var starting: String?
    @State private var playback: PresentedPlayback?
    @State private var playbackError: String?

    var body: some View {
        let share = app.media.shares.share(sourceID)
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Try again") { Task { await load() } }
                }
                .themedRows()
            } else if let entries {
                let shown = ShareListing.search(entries, query)
                Section {
                    if shown.isEmpty {
                        Text(query.isEmpty ? "No folders or videos here." : "Nothing here matches “\(query)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shown) { entry in
                        if entry.folder {
                            NavigationLink(value: Route.mediaShare(sourceID: sourceID, path: entry.path)) {
                                Label(entry.name, systemImage: "folder.fill")
                            }
                        } else {
                            fileRow(entry)
                        }
                    }
                } footer: {
                    if path == "/", let share {
                        Text(share.subtitle)
                    }
                }
                .themedRows()
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            if path.isEmpty || path == "/", let share {
                ServerRemoveRow(target: ServerRemovalTarget(kind: .share(sourceID), name: share.name)) { dismiss() }
                    .serverRemoveListRow()
            }
        }
        .themedBackground()
        .navigationTitle(path == "/" ? share?.name ?? "Shared folder" : ShareListing.lastSegment(path))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search this folder")
        .task { await load() }
        .refreshable { await load() }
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
        MediaTarget(sourceID: sourceID, url: entry.path, title: entry.title, coverURL: nil, kind: .movie)
    }

    private func load() async {
        do {
            entries = try await app.media.shares.browser(sourceID).list(path)
            error = nil
            LibraryServerStatusStore.shared.markReachable(sourceID)
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            LibraryServerStatusStore.shared.markFailed(sourceID, error: error)
        }
    }

    /// Stores the file as a title (once), then plays it from where it was left.
    private func play(_ entry: ShareEntry) {
        starting = entry.path
        Task {
            defer { starting = nil }
            let model = MediaDetailModel(target: target(entry))
            await model.loadShare(app: app)
            do {
                if let failure = model.error {
                    throw ShareFolderError(message: failure)
                }
                playback = try await model.session(app: app, episode: nil, incognito: preferences.incognitoMode)
            } catch {
                Haptics.play(.failure)
                playbackError = error.localizedDescription
            }
        }
    }
}

private struct ShareFolderError: LocalizedError {
    let message: String

    var errorDescription: String? {
        message
    }
}
