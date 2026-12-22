import SourceRuntime
import SwiftUI

/// A Suwayomi record opens its Yorin server's page when a connection added it, else the Suwayomi server page.
struct SuwayomiOrYorinServerView: View {
    let serverID: Int64
    @Environment(AppModel.self) private var app

    var body: some View {
        if let connection = app.yorinServer.connection(forSuwayomi: serverID) {
            YorinServerPage(serverID: connection.serverID)
        } else {
            SuwayomiServerView(serverID: serverID)
        }
    }
}

/// A connected Yorin server's page: its state, the Mihon and CloudStream engines, the repositories on it, Remove.
struct YorinServerPage: View {
    let serverID: Int64

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss
    @State private var repos: [YorinServerRepo] = []
    @State private var mihonRepos: [MihonRepoInfo] = []
    @State private var mihonInstalled: Int?
    @State private var mihonUpdates = 0
    @State private var checking = false
    @State private var addingRepo = false
    @State private var repoLink = ""
    @State private var repoMessage: String?
    @State private var removing: ServerRemovalTarget?

    private var accent: Color {
        palette.readableAccent(on: palette.background)
    }

    var body: some View {
        let server = app.yorinServer.server(serverID)
        ScrollView {
            if let server {
                VStack(alignment: .leading, spacing: 0) {
                    header(server)
                    statusCard(server)
                    if server.engineText[YorinServerRules.suwayomi] != nil || server.suwayomiServerID != nil {
                        mihonSection(server)
                    }
                    if server.engineText[YorinServerRules.cloudstream] != nil || !server.addons.isEmpty {
                        cloudStreamSection(server)
                    }
                    if !server.engines.isEmpty || !server.addons.isEmpty {
                        repositories(server)
                    }
                    removeRow(server)
                }
            }
        }
        .themedBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
        .serverRemovalDialog($removing) { dismiss() }
        .alert("Add a repository", isPresented: $addingRepo) {
            TextField("Repository link", text: $repoLink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Add") { Task { await addRepo() } }
            Button("Cancel", role: .cancel) { repoLink = "" }
        } message: {
            Text("Paste a Mihon or CloudStream repository link.")
        }
        .alert(
            "Repository", isPresented: Binding { repoMessage != nil } set: {
                if !$0 {
                    repoMessage = nil
                }
            }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(repoMessage ?? "")
        }
        .accessibilityIdentifier("yorinServer.page")
    }

    // MARK: Sections

    private func header(_ server: YorinServerRecord) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 60, height: 60)
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).font(.largeTitle.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                Text("Yorin server · \(server.location)").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    /// The engine on this iPhone is versioned by its runtime number; a server elsewhere by its own version.
    private func connectedDetail(_ server: YorinServerRecord) -> String {
        if server.isOnThisIPhone {
            let runtime = app.yorinServer.engineStatus?.runtime
                ?? app.localExtensions.download.installed.flatMap { Int($0.version) }
            let line = LocalEngineLiveness.versionLine(version: server.version, runtime: runtime)
            return line.isEmpty ? " · running on this iPhone" : " · " + line
        }
        return " · server \(server.version ?? "?"), up to date"
    }

    private func statusCard(_ server: YorinServerRecord) -> some View {
        let state = server.parsedState
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Circle().fill(state == .connected ? Color.green : Color.orange).frame(width: 10, height: 10)
                if state == .connected {
                    (Text("Connected").fontWeight(.semibold)
                        + Text(connectedDetail(server)).foregroundStyle(.secondary))
                        .font(.subheadline)
                } else {
                    Text("Paused").font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                if checking {
                    ProgressView().controlSize(.small)
                } else if state != .connected {
                    Button("Retry") { Task { await refresh() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }
            if state != .connected {
                Text(YorinServerText.state(state, onThisIPhone: server.isOnThisIPhone))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Its sources and add-ons stay in Yorin and work again when it answers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sourcesCard()
        .padding(.horizontal, 16)
        .accessibilityIdentifier("yorinServer.status")
    }

    private func mihonSection(_ server: YorinServerRecord) -> some View {
        let ready = server.engines.contains(YorinServerRules.suwayomi)
        let count = suwayomiSources(server).count
        return VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("MIHON EXTENSIONS · THROUGH SUWAYOMI")
            VStack(spacing: 0) {
                if let id = server.suwayomiServerID {
                    NavigationLink {
                        YorinServerSourcesList(suwayomiID: id)
                    } label: {
                        line("Sources", "\(count) source\(count == 1 ? "" : "s") in Manga")
                    }
                    .buttonStyle(.plain)
                    SourcesDividerFlat()
                    NavigationLink {
                        SuwayomiExtensionsView(serverID: id)
                    } label: {
                        line(
                            "Extensions",
                            mihonInstalled.map { "\($0) installed" } ?? "Manage on the server",
                            badge: mihonUpdates > 0 ? "\(mihonUpdates) update\(mihonUpdates == 1 ? "" : "s")" : nil
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    line(
                        "Suwayomi",
                        server.engineText[YorinServerRules.suwayomi] ?? (ready ? "Running" : "Not running"),
                        chevron: false
                    )
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private func cloudStreamSection(_ server: YorinServerRecord) -> some View {
        let installed = repos.flatMap(\.extensions).filter(\.isInstalled).count
        let count = server.addons.count
        return VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("CLOUDSTREAM EXTENSIONS")
            VStack(spacing: 0) {
                NavigationLink {
                    YorinServerAddonsView(serverID: serverID)
                } label: {
                    line("Add-ons", "\(count) extension\(count == 1 ? "" : "s") in Movies & TV and Anime")
                }
                .buttonStyle(.plain)
                SourcesDividerFlat()
                NavigationLink {
                    YorinServerExtensionsView(serverID: serverID)
                } label: {
                    line("Extensions", "\(repos.isEmpty ? count : installed) installed")
                }
                .buttonStyle(.plain)
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private func repositories(_ server: YorinServerRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("REPOSITORIES ON THIS SERVER")
            VStack(spacing: 0) {
                ForEach(mihonRepos, id: \.url) { repo in
                    NavigationLink {
                        if let id = server.suwayomiServerID {
                            SuwayomiExtensionsView(serverID: id)
                        }
                    } label: {
                        repoLine(repo.name, badge: "MIHON", tint: .indigo, count: repo.count)
                    }
                    .buttonStyle(.plain)
                    SourcesDividerFlat()
                }
                ForEach(repos, id: \.url) { repo in
                    NavigationLink {
                        CloudStreamRepoPage(serverID: serverID, url: repo.url)
                    } label: {
                        repoLine(repo.name, badge: "CLOUDSTREAM", tint: .orange, count: repo.extensionCount)
                    }
                    .buttonStyle(.plain)
                    SourcesDividerFlat()
                }
                Button { addingRepo = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                        Text("Add repository")
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(server.parsedState != .connected)
                .accessibilityIdentifier("yorinServer.addRepo")
            }
            .sourcesCard()
            .padding(.horizontal, 16)
            Text("Paste a Mihon or CloudStream repository link anywhere in Yorin and it's added to this server.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 22)
                .padding(.top, 8)
        }
    }

    private func repoLine(_ name: String, badge: String, tint: Color, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
            HStack(spacing: 6) {
                Text(badge)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                if let count {
                    Text("\(count) extension\(count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                .padding(.trailing, 14)
        }
        .contentShape(Rectangle())
    }

    private func removeRow(_ server: YorinServerRecord) -> some View {
        VStack(spacing: 8) {
            Button("Remove server", role: .destructive) {
                removing = ServerRemovalTarget(kind: .yorinServer(serverID), name: server.name)
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .sourcesCard()
            .padding(.horizontal, 16)
            .accessibilityIdentifier("yorinServer.remove")
            Text("Titles stay in your library. They show as missing until you connect again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.top, 24)
        .padding(.bottom, 30)
        .frame(maxWidth: .infinity)
    }

    private func line(_ title: String, _ subtitle: String, badge: String? = nil, chevron: Bool = true) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            if let badge {
                Text(badge)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(accent, in: Capsule())
            }
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    // MARK: Data

    private func suwayomiSources(_ server: YorinServerRecord) -> [SuwayomiSource] {
        guard let id = server.suwayomiServerID else { return [] }
        return app.sources.compactMap { $0 as? SuwayomiSource }.filter { $0.serverID == id }
    }

    private func refresh() async {
        guard !checking else { return }
        #if DEBUG
            if app.yorinServer.frozen {
                repos = YorinServerDebugSeed.sampleRepos
                mihonRepos = YorinServerDebugSeed.sampleMihonRepos
                mihonInstalled = 18
                mihonUpdates = 2
                return
            }
        #endif
        checking = true
        await app.yorinServer.refresh(serverID)
        checking = false
        guard let now = app.yorinServer.server(serverID), now.parsedState == .connected else { return }
        repos = await (try? app.yorinServer.repos(now)) ?? repos
        await loadMihonRepos(now)
        if let id = now.suwayomiServerID, let managed = app.suwayomi.server(id),
           let list = try? await app.suwayomi.client(managed).extensions(refresh: false) {
            mihonInstalled = list.filter(\.isInstalled).count
            mihonUpdates = list.filter { $0.isInstalled && $0.hasUpdate }.count
        }
    }

    private func loadMihonRepos(_ record: YorinServerRecord) async {
        let links = await app.yorinServer.mihonRepos(record)
        mihonRepos = await withTaskGroup(of: MihonRepoInfo.self) { group in
            for link in links {
                group.addTask { await MihonRepoInfo.describe(link) }
            }
            var found: [MihonRepoInfo] = []
            for await info in group {
                found.append(info)
            }
            return links.compactMap { link in found.first { $0.url == link } }
        }
    }

    private func addRepo() async {
        guard let record = app.yorinServer.server(serverID) else { return }
        let text = repoLink
        repoLink = ""
        guard let found = await app.yorinServer.classifyRepository(text) else {
            repoMessage = "That isn't a Mihon or CloudStream repository link."
            return
        }
        do {
            try await app.yorinServer.add(YorinServerHub.RepoOffer(
                serverID: serverID, serverName: record.name, kind: found.kind, url: found.url
            ))
            repos = await (try? app.yorinServer.repos(record)) ?? repos
            await loadMihonRepos(record)
        } catch {
            repoMessage = error.localizedDescription
        }
    }
}

/// A Mihon repository on the server: its link, a name and how many extensions it lists, as far as the link says.
struct MihonRepoInfo: Equatable {
    let url: String
    let name: String
    let count: Int?

    static func describe(_ link: String) async -> MihonRepoInfo {
        var name = URL(string: link)?.host ?? link
        var count: Int?
        var candidates = [link]
        if let url = URL(string: link), !url.lastPathComponent.contains("index") {
            candidates.append(url.deletingLastPathComponent().appendingPathComponent("index.min.json").absoluteString)
        }
        for candidate in candidates {
            guard let text = await YorinServerHub.fetch(candidate),
                  let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { continue }
            if let list = json as? [Any] {
                count = count ?? list.count
            } else if let meta = (json as? [String: Any])?["meta"] as? [String: Any],
                      let title = meta["name"] as? String, !title.isEmpty {
                name = title
            }
        }
        return MihonRepoInfo(url: link, name: name, count: count)
    }
}

/// The hairline between the rows of a page card that have no icon.
private struct SourcesDividerFlat: View {
    var body: some View {
        Divider().padding(.leading, 14)
    }
}

/// The Mihon sources a Yorin server runs; each opens like any source.
struct YorinServerSourcesList: View {
    let suwayomiID: Int64
    @Environment(AppModel.self) private var app

    var body: some View {
        let sources = app.sources.compactMap { $0 as? SuwayomiSource }
            .filter { $0.serverID == suwayomiID }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        List {
            Section {
                ForEach(sources, id: \.id) { source in
                    NavigationLink(value: Route.source(id: source.id, listing: .popular)) {
                        HStack(spacing: 12) {
                            SourceIcon(name: source.name, url: source.iconURL, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                SourceTitle(name: source.name, isNSFW: source.isNSFW)
                                Text(SourceSections.languageName(source.lang)).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Titles you add from these sources go into your manga library and update like any other.")
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The CloudStream extensions the server's repositories offer: install, update and remove run on the server.
struct YorinServerExtensionsView: View {
    let serverID: Int64

    @Environment(AppModel.self) private var app
    @State private var repos: [YorinServerRepo] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                }
                .themedRows()
            }
            ForEach(repos, id: \.url) { repo in
                Section(repo.name) {
                    ForEach(repo.extensions) { ext in
                        CloudStreamExtensionRow(serverID: serverID, repoUrl: repo.url, ext: ext)
                    }
                }
                .themedRows()
            }
            if !loading, repos.isEmpty, error == nil {
                Text("This server has no repositories yet. Add one on its page.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .themedBackground()
        .overlay {
            if loading, repos.isEmpty {
                ProgressView()
            }
        }
        .navigationTitle("CloudStream extensions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let record = app.yorinServer.server(serverID) else { return }
        do {
            repos = try await app.yorinServer.repos(record)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// The add-ons a Yorin server added, read-only: they come from the server, so removing the server removes them.
struct YorinServerAddonsView: View {
    let serverID: Int64

    @Environment(AppModel.self) private var app

    var body: some View {
        let server = app.yorinServer.server(serverID)
        let keys = Set(server?.addons.values.map(\.self) ?? [])
        let addons = app.media.stremio.addons.filter { keys.contains($0.key) }
        List {
            Section {
                ForEach(addons) { addon in
                    NavigationLink(value: Route.stremioAddon(key: addon.key)) {
                        HStack(spacing: 12) {
                            StremioAddonLogo(url: app.yorinServer.iconURL(forAddon: addon.key) ?? addon.manifest.logo)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(addon.name).lineLimit(1)
                                Text(server?.isPaused == true ? "Paused" : addon.servesLine)
                                    .font(.caption)
                                    .foregroundStyle(server?.isPaused == true ? Color.orange : Color.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                if addons.isEmpty {
                    Text("No add-ons yet. Install a CloudStream extension on the server's page.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("These add-ons come from \(server?.name ?? "the server") and are managed there. They appear in "
                    + "Movies & TV and Anime like any other.")
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Add-ons")
        .navigationBarTitleDisplayMode(.inline)
    }
}
