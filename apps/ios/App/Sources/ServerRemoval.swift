import SwiftUI

/// A server (Suwayomi, Jellyfin/Emby, shared folder or book catalog) the user is about to remove.
struct ServerRemovalTarget: Identifiable, Equatable {
    enum Kind: Equatable {
        case suwayomi(Int64)
        case yorinServer(Int64)
        case jellyfin(Int64)
        case share(Int64)
        case book(Int64)
    }

    let kind: Kind
    let name: String

    var id: String {
        switch kind {
        case let .suwayomi(id): "suwayomi:\(id)"
        case let .yorinServer(id): "yorin:\(id)"
        case let .jellyfin(id): "jellyfin:\(id)"
        case let .share(id): "share:\(id)"
        case let .book(id): "book:\(id)"
        }
    }

    /// What happens to the titles that came from the server.
    var message: String {
        switch kind {
        case .suwayomi:
            "Its sources leave your lists. Manga in your library stay; they update again once you add the "
                + "server back, or migrate them to another source."
        case .yorinServer:
            "Its sources and add-ons leave your lists. Titles in your library stay; they show as missing until you "
                + "connect again."
        default:
            "Titles in your library stay."
        }
    }

    init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }

    init?(_ item: SourceListItem) {
        switch item.target {
        case let .suwayomi(id): self.init(kind: .suwayomi(id), name: item.name)
        case let .jellyfin(id): self.init(kind: .jellyfin(id), name: item.name)
        case let .share(id): self.init(kind: .share(id), name: item.name)
        case let .bookServer(id): self.init(kind: .book(id), name: item.name)
        default: return nil
        }
    }

    @MainActor
    func remove(app: AppModel) async {
        switch kind {
        case let .suwayomi(id):
            if let connection = app.yorinServer.connection(forSuwayomi: id) {
                await app.yorinServer.disconnect(connection.serverID)
            } else if let server = app.suwayomi.server(id) {
                await app.suwayomi.remove(server)
            }
        case let .yorinServer(id):
            await app.yorinServer.disconnect(id)
        case let .jellyfin(id):
            if let server = app.media.jellyfin.server(id) {
                await app.media.jellyfin.remove(server)
            }
        case let .share(id):
            if let share = app.media.shares.share(id) {
                app.media.shares.remove(share)
            }
        case let .book(id):
            if let server = app.novels.servers.server(id) {
                app.novels.servers.remove(server)
            }
        }
    }
}

private struct ServerRemovalDialog: ViewModifier {
    @Binding var target: ServerRemovalTarget?
    let onRemoved: () -> Void
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Remove \(target?.name ?? "server")?",
            isPresented: Binding { target != nil } set: {
                if !$0 {
                    target = nil
                }
            },
            titleVisibility: .visible,
            presenting: target
        ) { pending in
            Button("Remove server", role: .destructive) {
                Task {
                    await pending.remove(app: app)
                    onRemoved()
                }
            }
        } message: { pending in
            Text(pending.message)
        }
    }
}

extension View {
    /// The confirmation every server removal goes through: "Remove <name>?", what happens to its titles, Remove.
    func serverRemovalDialog(
        _ target: Binding<ServerRemovalTarget?>,
        onRemoved: @escaping () -> Void = {}
    ) -> some View {
        modifier(ServerRemovalDialog(target: target, onRemoved: onRemoved))
    }

    /// Long-press "Remove server" on a server row.
    func removeServerMenu(_ target: ServerRemovalTarget?, request: Binding<ServerRemovalTarget?>) -> some View {
        contextMenu {
            if let target {
                Button("Remove server", systemImage: "trash", role: .destructive) { request.wrappedValue = target }
            }
        }
    }
}

/// The last row of a server's page, like "Remove repository": a destructive card and a line on what stays.
struct ServerRemoveRow: View {
    let target: ServerRemovalTarget
    var onRemoved: () -> Void = {}

    @State private var confirming: ServerRemovalTarget?

    var body: some View {
        VStack(spacing: 8) {
            Button("Remove server", role: .destructive) { confirming = target }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .sourcesCard()
                .padding(.horizontal, 16)
                .accessibilityIdentifier("server.remove")
            Text(target.message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .serverRemovalDialog($confirming, onRemoved: onRemoved)
    }
}

extension View {
    /// `ServerRemoveRow` as the last row of a `List`, with no row chrome.
    func serverRemoveListRow() -> some View {
        listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
    }
}
