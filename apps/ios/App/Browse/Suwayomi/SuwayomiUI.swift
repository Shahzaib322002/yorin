import MangaCore
import SourceRuntime
import SwiftUI

/// A Suwayomi server's tile: the server glyph on its colour (Suwayomi's blue-violet).
struct SuwayomiIcon: View {
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous)
            .fill(Color.purple.gradient)
            .overlay {
                Image(systemName: "book.pages.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The plain sentence on why Suwayomi exists, with the setup guide link.
struct SuwayomiExplainer: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SuwayomiHub.explainer)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: SuwayomiHub.guideURL) {
                Label("How to set it up", systemImage: "arrow.up.right.square")
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// A server row: icon, name, "Suwayomi · host · user · 12 sources" (or the missing-password line in orange).
struct SuwayomiServerRow: View {
    let server: SuwayomiServerRecord
    var iconSize: CGFloat = 36

    @Environment(AppModel.self) private var app

    var body: some View {
        let ready = app.suwayomi.hasPassword(server)
        HStack(spacing: 12) {
            SuwayomiIcon(size: iconSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).lineLimit(1)
                Text(ready ? "\(server.subtitle) · \(sourceCount)" : "Password missing · add it again")
                    .font(.caption)
                    .foregroundStyle(ready ? .secondary : Color.orange)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 44)
    }

    private var sourceCount: String {
        "\(server.sources.count) source\(server.sources.count == 1 ? "" : "s")"
    }
}

/// Manga › Sources: each Suwayomi server's sources under the server's name, like installed sources (a source opens
/// its listing on this tab), the server's page, and "Connect a Suwayomi server".
struct SuwayomiSourcesSections: View {
    let connect: () -> Void

    @Environment(AppModel.self) private var app
    @State private var removing: SuwayomiServerRecord?

    var body: some View {
        let servers = app.suwayomi.servers
        ForEach(servers) { server in
            let sources = app.sources.compactMap { $0 as? SuwayomiSource }
                .filter { $0.serverID == server.serverID }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            Section {
                ForEach(sources, id: \.id) { source in
                    NavigationLink(value: Route.source(id: source.id, listing: .popular)) {
                        HStack(spacing: 12) {
                            SourceIcon(name: source.name, url: source.iconURL, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                SourceTitle(name: source.name, isNSFW: source.isNSFW)
                                Text("\(SourceSections.languageName(source.lang)) · Suwayomi")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("sources.suwayomi.source")
                }
                NavigationLink(value: Route.suwayomiServer(id: server.serverID)) {
                    Label(
                        sources.isEmpty ? "No sources yet: install extensions on the server" : "Server & extensions",
                        systemImage: "puzzlepiece.extension"
                    )
                }
                .swipeActions {
                    Button("Remove server", role: .destructive) { removing = server }
                }
                .contextMenu {
                    Button("Remove server", systemImage: "trash", role: .destructive) { removing = server }
                }
            } header: {
                CountedHeader(
                    title: SourceSections.title(server: SourceServer(id: server.serverID, name: server.name)),
                    count: sources.count
                )
            }
            .themedRows()
        }
        Section {
            Button(action: connect) {
                HStack(spacing: 12) {
                    SuwayomiIcon(size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connect a Suwayomi server").foregroundStyle(Color.primary)
                        Text(servers.isEmpty ? SuwayomiHub.explainer : "Add another server")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
            .accessibilityIdentifier("sources.suwayomi.connect")
        }
        .themedRows()
        .confirmationDialog(
            "Remove \(removing?.name ?? "server")?",
            isPresented: Binding { removing != nil } set: {
                if !$0 {
                    removing = nil
                }
            },
            titleVisibility: .visible
        ) {
            Button("Remove server", role: .destructive) {
                if let server = removing {
                    Task { await app.suwayomi.remove(server) }
                }
            }
        } message: {
            Text("Its sources leave your lists. Manga in your library stay; they update again once you add the "
                + "server back, or migrate them to another source.")
        }
    }
}

/// Sources › Your servers & folders: the Suwayomi servers (swipe to remove, with a confirmation).
struct SuwayomiServersSection: View {
    @Environment(AppModel.self) private var app
    @State private var removing: SuwayomiServerRecord?

    var body: some View {
        let hub = app.suwayomi
        Section {
            if hub.servers.isEmpty {
                SuwayomiExplainer()
            }
            ForEach(hub.servers) { server in
                NavigationLink(value: Route.suwayomiServer(id: server.serverID)) {
                    SuwayomiServerRow(server: server)
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { removing = server }
                }
                .contextMenu {
                    Button("Remove server", systemImage: "trash", role: .destructive) { removing = server }
                }
            }
        } header: {
            Text("Suwayomi (manga)")
        } footer: {
            Text("Yorin talks only to your server. Its password stays in the Keychain.")
        }
        .themedRows()
        .confirmationDialog(
            "Remove \(removing?.name ?? "server")?",
            isPresented: Binding { removing != nil } set: {
                if !$0 {
                    removing = nil
                }
            },
            titleVisibility: .visible
        ) {
            Button("Remove server", role: .destructive) {
                if let server = removing {
                    Task { await hub.remove(server) }
                }
            }
        } message: {
            Text("Manga in your library stay; they update again once you add the server back.")
        }
    }
}

/// A Suwayomi server's page: its sources (each opens the normal source page), its extensions and its web UI.
struct SuwayomiServerView: View {
    let serverID: Int64

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        let server = app.suwayomi.server(serverID)
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                .themedRows()
            }
            Section {
                NavigationLink {
                    SuwayomiExtensionsView(serverID: serverID)
                } label: {
                    Label("Extensions", systemImage: "puzzlepiece.extension")
                }
                if let server, let url = URL(string: server.url) {
                    Link(destination: url) {
                        Label("Open the server's web page", systemImage: "safari")
                    }
                }
            }
            .themedRows()
            Section {
                if let server, server.sources.isEmpty {
                    Text("No sources on this server yet. Install an extension under Extensions.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(sources, id: \.id) { source in
                    NavigationLink(value: Route.source(id: source.id, listing: .popular)) {
                        HStack(spacing: 12) {
                            SourceIcon(name: source.name, url: source.iconURL, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name).lineLimit(1)
                                Text(SourceSections.languageName(source.lang))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Sources")
            } footer: {
                Text("Titles you add from these sources go into your manga library and update like any other.")
            }
            .themedRows()
            if let server {
                ServerRemoveRow(target: ServerRemovalTarget(kind: .suwayomi(serverID), name: server.name)) { dismiss() }
                    .serverRemoveListRow()
            }
        }
        .themedBackground()
        .navigationTitle(server?.name ?? "Suwayomi")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task { await refresh() }
    }

    private var sources: [SuwayomiSource] {
        app.sources.compactMap { $0 as? SuwayomiSource }.filter { $0.serverID == serverID }
    }

    private func refresh() async {
        do {
            try await app.suwayomi.refreshSources(serverID)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The server's extensions: install, update and uninstall run on the server; the source list follows.
struct SuwayomiExtensionsView: View {
    let serverID: Int64

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var extensions: [SuwayomiExtension] = []
    @State private var loading = false
    @State private var working: Set<String> = []
    @State private var error: String?
    @State private var query = ""

    var body: some View {
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                .themedRows()
            }
            section("Updates", filtered.filter { $0.isInstalled && $0.hasUpdate })
            section("Installed", filtered.filter { $0.isInstalled && !$0.hasUpdate })
            section("Available", filtered.filter { !$0.isInstalled })
            if !loading, extensions.isEmpty, error == nil {
                Section {
                    Text(
                        "The server lists no extensions. Add an extension repository in its web page (Settings › Browse)."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .themedRows()
            }
        }
        .themedBackground()
        .overlay {
            if loading, extensions.isEmpty {
                ProgressView()
            }
        }
        .searchable(text: $query, prompt: "Search extensions")
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(refresh: false) }
        .refreshable { await load(refresh: true) }
    }

    private var filtered: [SuwayomiExtension] {
        let term = query.trimmingCharacters(in: .whitespaces)
        let languages = preferences.enabledLanguages
        return extensions.filter { ext in
            term.isEmpty ? (ext.isInstalled || languages.contains(ext.lang) || ext.lang == "all")
                : ext.name.localizedCaseInsensitiveContains(term)
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [SuwayomiExtension]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { ext in
                    row(ext)
                }
            }
            .themedRows()
        }
    }

    private func row(_ ext: SuwayomiExtension) -> some View {
        HStack(spacing: 12) {
            SourceIcon(name: ext.name, url: ext.iconURL.flatMap(URL.init(string:)), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(ext.name).lineLimit(1)
                Text(caption(ext))
                    .font(.caption)
                    .foregroundStyle(ext.isObsolete ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 8)
            if working.contains(ext.pkgName) {
                ProgressView()
            } else if ext.isInstalled {
                if ext.hasUpdate {
                    Button("Update") { Task { await run(ext, .update) } }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
                Button("Remove", role: .destructive) { Task { await run(ext, .uninstall) } }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            } else {
                Button("Install") { Task { await run(ext, .install) } }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
    }

    /// "English · 1.4.2 · 18+ · Obsolete".
    private func caption(_ ext: SuwayomiExtension) -> String {
        var parts = [SourceSections.languageName(ext.lang), ext.versionName]
        if ext.isNSFW {
            parts.append("18+")
        }
        if ext.isObsolete {
            parts.append("Obsolete")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func load(refresh: Bool) async {
        guard let server = app.suwayomi.server(serverID) else { return }
        loading = true
        defer { loading = false }
        do {
            extensions = try await app.suwayomi.client(server).extensions(refresh: refresh)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func run(_ ext: SuwayomiExtension, _ action: SuwayomiExtensionAction) async {
        guard let server = app.suwayomi.server(serverID) else { return }
        working.insert(ext.pkgName)
        defer { working.remove(ext.pkgName) }
        do {
            try await app.suwayomi.client(server).setExtension(ext.pkgName, action)
            try await app.suwayomi.refreshSources(serverID)
            extensions = try await app.suwayomi.client(server).extensions(refresh: false)
            Haptics.play(.success)
        } catch {
            self.error = error.localizedDescription
            Haptics.play(.failure)
        }
    }
}
