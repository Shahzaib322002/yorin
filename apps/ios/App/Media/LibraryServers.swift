import MediaCore
import Observation
import SwiftUI

extension LibraryServerKind {
    /// Jellyfin and Emby: a server; WebDAV: a folder; SMB: a network drive.
    var symbol: String {
        switch self {
        case .jellyfin, .emby: "server.rack"
        case .webdav: "folder.fill"
        case .smb: "externaldrive.connected.to.line.below"
        }
    }

    var tint: Color {
        switch self {
        case .jellyfin: .indigo
        case .emby: .green
        case .webdav: .teal
        case .smb: .orange
        }
    }
}

extension MediaHub {
    /// Every server and share, servers first, as Library shows them.
    var libraryServers: [LibraryServer] {
        let servers = jellyfin.servers.map {
            LibraryServer(sourceID: $0.sourceID, kind: LibraryServerKind($0.kind), name: $0.name)
        }
        return servers + shares.shares.map {
            LibraryServer(sourceID: $0.sourceID, kind: LibraryServerKind($0.kind), name: $0.name)
        }
    }
}

/// A server's tile: its glyph on the kind's colour.
struct LibraryServerIcon: View {
    let kind: LibraryServerKind
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(kind.tint.gradient)
            .overlay {
                Image(systemName: kind.symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The small corner badge on a library poster from a server, so those titles stand out under "All".
struct LibraryServerBadge: View {
    let kind: LibraryServerKind

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(kind.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .accessibilityLabel("From \(kind.name)")
    }
}

/// What Library knows about each server between visits: movie and show counts (one `/Items/Counts` call per server,
/// at most every ten minutes), whether the last request failed and whether the server refused the token. Kept in
/// memory only; nothing is sent anywhere but the user's own server.
@MainActor
@Observable
final class LibraryServerStatusStore {
    static let shared = LibraryServerStatusStore()

    private(set) var counts: [Int64: JellyfinCounts] = [:]
    private(set) var failed: Set<Int64> = []
    private(set) var refused: Set<Int64> = []
    @ObservationIgnored private var checked: [Int64: Date] = [:]
    @ObservationIgnored private static let interval: TimeInterval = 600

    /// A request to the server or share worked (its page or folder loaded).
    func markReachable(_ sourceID: Int64) {
        failed.remove(sourceID)
        refused.remove(sourceID)
    }

    /// A request to it failed. A refused sign-in counts as signed out, anything else as "Can't reach".
    func markFailed(_ sourceID: Int64, error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return
        }
        if case JellyfinError.unauthorized = error {
            refused.insert(sourceID)
        } else if error is JellyfinHubError || error is ShareHubError {
            return
        } else {
            failed.insert(sourceID)
        }
    }

    func status(_ server: LibraryServer, hub: MediaHub) -> LibraryServerStatus {
        let signedIn: Bool = if server.kind.isShare {
            hub.shares.share(server.sourceID).map { hub.shares.hasPassword($0) } ?? false
        } else {
            hub.jellyfin.server(server.sourceID).map { hub.jellyfin.isSignedIn($0) } ?? false
        }
        return .resolve(
            signedIn: signedIn && !refused.contains(server.sourceID),
            lastRequestFailed: failed.contains(server.sourceID),
            counts: counts[server.sourceID]
        )
    }

    /// Asks each signed-in Jellyfin or Emby server for its counts, unless it was asked recently.
    func refresh(hub: MediaHub) async {
        let now = Date()
        var due: [(Int64, JellyfinClient)] = []
        for server in hub.jellyfin.servers where hub.jellyfin.isSignedIn(server) {
            let id = server.sourceID
            if let last = checked[id], now.timeIntervalSince(last) < Self.interval {
                continue
            }
            guard let client = try? hub.jellyfin.client(id) else { continue }
            checked[id] = now
            due.append((id, client))
        }
        guard !due.isEmpty else { return }
        let results = await Self.fetchCounts(due)
        for (id, result) in results {
            switch result {
            case let .success(counts):
                self.counts[id] = counts
                markReachable(id)
            case let .failure(error):
                checked[id] = nil
                markFailed(id, error: error)
            }
        }
    }

    /// Every server at once, so one that can't be reached doesn't hold up the others.
    private nonisolated static func fetchCounts(
        _ due: [(Int64, JellyfinClient)]
    ) async -> [(Int64, Result<JellyfinCounts?, Error>)] {
        await withTaskGroup(of: (Int64, Result<JellyfinCounts?, Error>).self) { group in
            for (id, client) in due {
                group.addTask {
                    do {
                        return try await (id, .success(client.counts()))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }
            var results: [(Int64, Result<JellyfinCounts?, Error>)] = []
            for await result in group {
                results.append(result)
            }
            return results
        }
    }
}

/// Library's "Your servers" strip: one card per server and share (icon, name, status line), then "+ Add server".
/// Nothing is drawn when there are no servers.
struct LibraryServersStrip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var adding: MediaServerAddSheet.Prefill?
    private var status = LibraryServerStatusStore.shared

    var body: some View {
        let servers = app.media.libraryServers
        if !servers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                MediaSectionHeader(title: "Your servers", systemImage: "server.rack")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(servers) { server in
                            card(server)
                        }
                        addCard
                    }
                    .padding(.horizontal, 16)
                }
            }
            .task(id: servers.map(\.sourceID)) { await status.refresh(hub: app.media) }
            .sheet(item: $adding) { prefill in
                MediaServerAddSheet(prefill: prefill)
            }
        }
    }

    private func card(_ server: LibraryServer) -> some View {
        let state = status.status(server, hub: app.media)
        return Button {
            open(server, state: state)
        } label: {
            HStack(spacing: 10) {
                LibraryServerIcon(kind: server.kind, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Text(state.text())
                        .font(.caption)
                        .foregroundStyle(state.isProblem ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(width: 236, alignment: .leading)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(server.name), \(server.kind.name), \(state.text())")
    }

    private var addCard: some View {
        Button {
            adding = MediaServerAddSheet.Prefill()
        } label: {
            Label("Add server", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primary)
                .padding(.horizontal, 16)
                .frame(height: 56)
                .background(palette.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// A signed-out server (or a share whose password is gone) opens Add server filled in; otherwise its page.
    private func open(_ server: LibraryServer, state: LibraryServerStatus) {
        Haptics.play(.selection)
        if state == .signedOut {
            adding = prefill(server)
            return
        }
        navigate(server.kind.isShare ? .mediaShare(sourceID: server.sourceID, path: "/")
            : .mediaServer(sourceID: server.sourceID))
    }

    private func prefill(_ server: LibraryServer) -> MediaServerAddSheet.Prefill {
        if let share = app.media.shares.share(server.sourceID) {
            return .init(kind: share.kind == .smb ? .smb : .webdav, address: share.url, username: share.userName)
        }
        if let record = app.media.jellyfin.server(server.sourceID) {
            return .init(kind: .jellyfin, address: record.url, username: record.userName)
        }
        return .init()
    }
}
