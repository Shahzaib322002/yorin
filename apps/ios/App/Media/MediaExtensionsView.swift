import MangaCore
import MangaData
import MediaRuntime
import SwiftUI

/// One section of the Sources hub (`MediaExtensionsView`): Sources has the manga Extensions page's structure
/// (Manage repositories, updates, installed, available by language) with type chips; Add-ons lists the installed
/// Stremio add-ons; Servers lists the media servers and shared folders.
struct MediaSourcesSectionPage: View {
    enum Segment: String, CaseIterable, Identifiable {
        case sources = "Sources"
        case addons = "Add-ons"
        case servers = "Servers"

        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .sources: "Sources"
            case .addons: "Stremio add-ons"
            case .servers: "Your servers & folders"
            }
        }
    }

    @Environment(AppModel.self) private var app
    let segment: Segment
    @State private var model = MediaExtensionsModel()
    @State private var query = ""
    @State private var pendingUnverified: MediaRepoEntry?
    @State private var addingAddon = false
    @State private var addingServer = false
    @State private var removingServer: ServerRemovalTarget?

    var body: some View {
        List {
            if segment == .addons {
                if !app.media.stremio.hasStreamAddons {
                    SourcesHubExplainer(
                        systemImage: "puzzlepiece.extension.fill",
                        text: "Stremio add-ons find streams for movies, shows and anime. Paste an add-on's install "
                            + "link (from the add-on's website) with Add add-on."
                    )
                }
                StremioAddonsSections(adding: $addingAddon)
            } else if segment == .servers {
                MediaServersSections(adding: $addingServer)
                MediaSharesSection()
                LocalVideosSection()
                SuwayomiServersSection()
            } else {
                sourcesContent
            }
        }
        .themedBackground()
        .serverRemovalDialog($removingServer)
        .sheet(isPresented: $addingAddon) {
            StremioAddAddonSheet()
        }
        .sheet(isPresented: $addingServer) {
            MediaServerAddSheet()
        }
        .navigationTitle(segment.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SourcesSearch(enabled: segment == .sources, query: $query))
        .refreshable { await model.refresh(hub: app.media, reload: true) }
        .task { await model.refresh(hub: app.media, reload: false) }
        .alert(
            "Install an unverified source?",
            isPresented: Binding { pendingUnverified != nil }
                set: {
                    if !$0 {
                        pendingUnverified = nil
                    }
                }
        ) {
            Button("Install") {
                if let entry = pendingUnverified {
                    Task { await model.install(entry, hub: app.media) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This source comes from a repo \(Brand.name) doesn't check. Its script runs in its own sandbox, "
                    + "but only install sources you trust."
            )
        }
    }

    @ViewBuilder
    private var sourcesContent: some View {
        // Your Jellyfin / Emby servers and shared folders, listed with the sources and opening their libraries.
        if query.isEmpty {
            MediaServersBrowseSection(removing: $removingServer)
            MediaSharesBrowseSection(removing: $removingServer)
        }
        Section {
            NavigationLink {
                MediaRepositoriesView { Task { await model.refresh(hub: app.media, reload: true) } }
            } label: {
                Label("Manage repositories", systemImage: "list.bullet.rectangle")
            }
        } footer: {
            Text("Sources are installed from repositories: add a repository's link, then install its sources here.")
        }
        .themedRows()
        if model.types.count > 2 {
            Section {
                CapsuleTabs(
                    items: model.types.map { .init(id: $0, title: typeTitle($0)) },
                    selection: $model.typeFilter
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        if let error = model.error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .themedRows()
        }
        ForEach(model.failures, id: \.self) { failure in
            Label(failure, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary)
        }
        rows("Updates", matching(model.updates))
        rows("Installed", matching(model.installed))
        ForEach(model.available) { section in
            rows(section.title, matching(section.rows))
        }
        if model.loading, model.rows.isEmpty {
            Section { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        } else if !model.loading, model.rows.isEmpty, model.error == nil {
            Section {
                ContentUnavailableView {
                    Label("No sources", systemImage: "shippingbox")
                } description: {
                    Text("No extension repositories yet. Add one by pasting its URL.")
                } actions: {
                    NavigationLink("Add a repository") { MediaRepositoriesView() }
                        .buttonStyle(.borderedProminent)
                    FindRepositoriesButton()
                }
                .listRowBackground(Color.clear)
            }
        }
    }

    private func matching(_ rows: [MediaExtensionsModel.Row]) -> [MediaExtensionsModel.Row] {
        query.isEmpty ? rows : rows.filter { $0.entry.name.localizedCaseInsensitiveContains(query) }
    }

    private func typeTitle(_ type: String) -> String {
        switch type {
        case "all": "All"
        case "tv": "TV"
        default: type.capitalized
        }
    }

    @ViewBuilder
    private func rows(_ title: String, _ rows: [MediaExtensionsModel.Row]) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { row in
                    MediaExtensionRow(row: row, busy: model.busy.contains(row.id)) {
                        if row.installed, !row.hasUpdate {
                            Task { await model.uninstall(row.id, hub: app.media) }
                        } else if !row.entry.isVerified, !row.installed {
                            pendingUnverified = row.entry
                        } else {
                            Task { await model.install(row.entry, hub: app.media) }
                        }
                    }
                }
            }
            .themedRows()
        }
    }
}

/// One source in the Extensions list: icon, name, language, version and type, badges, and its action.
private struct MediaExtensionRow: View {
    let row: MediaExtensionsModel.Row
    let busy: Bool
    let action: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            MediaSourceIcon(url: row.entry.iconURL, name: row.entry.name)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.entry.name)
                    if row.entry.nsfw {
                        Text("18+").font(.caption2.weight(.bold)).foregroundStyle(.red)
                    }
                }
                Text(([row.entry.lang.uppercased(), "v\(row.entry.version)"] + row.entry.types.map(\.capitalized))
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !row.entry.isVerified {
                    UnverifiedBadge()
                }
            }
            Spacer()
            if busy {
                ProgressView()
            } else if !row.entry.isSupported {
                Text("Needs update").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    if row.installed, app.media.source(id: row.id)?.hasSettings == true {
                        NavigationLink {
                            MediaSourceSettingsView(sourceID: row.id)
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(row.entry.name) settings")
                    }
                    Button(actionTitle, action: action)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .tint(row.installed && !row.hasUpdate ? .red : .accentColor)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var actionTitle: String {
        if row.hasUpdate {
            return "Update"
        }
        return row.installed ? "Remove" : "Install"
    }
}

/// Media repositories: add by URL (the format is detected), see each one's format, swipe to remove.
struct MediaRepositoriesView: View {
    var onChange: () -> Void = {}

    @Environment(AppModel.self) private var app
    @State private var repos: [MediaSourceRepoRecordSummary] = []
    @State private var text = ""
    @State private var adding = false
    @State private var message: String?
    @State private var refusedKind: RepositoryLinkCheck.Kind?
    @State private var removing: MediaSourceRepoRecordSummary?
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                TextField("https://…/index.json", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { add() }
                Button {
                    add()
                } label: {
                    if adding {
                        ProgressView()
                    } else {
                        Text("Add repository")
                    }
                }
                .disabled(adding || text.isEmpty)
                if refusedKind == .aniyomi {
                    Button("Open Add-ons and plugins") {
                        dismiss()
                        navigate(.mediaSourcesSection(.addons))
                    }
                }
            } header: {
                Text("Add")
            } footer: {
                Text(message ??
                    "Paste the URL of an extension repository. media.json and Zangetsu-format repos both work. "
                    + "Zangetsu sources show an Unverified badge.")
                    .foregroundStyle(message == nil ? Color.secondary : Color.orange)
            }
            .themedRows()
            Section {
                ForEach(repos) { repo in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(repo.name.isEmpty ? AppModel
                            .repositoryLabel(URL(string: repo.url) ?? URL(fileURLWithPath: "/")) : repo.name)
                        Text(repo.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        Text(MediaRepoInput.formatLabel(repo.kind)).font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { askToRemove(repo) }
                    }
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) { askToRemove(repo) }
                    }
                }
                if repos.isEmpty {
                    Text("No repositories").foregroundStyle(.secondary)
                }
            } header: {
                Text("Repositories")
            } footer: {
                FindRepositoriesButton()
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Repositories")
        .task { await load() }
        .confirmationDialog(
            "Remove \(removing?.name.isEmpty == false ? removing?.name ?? "" : "this repository")?",
            isPresented: Binding { removing != nil } set: {
                if !$0 {
                    removing = nil
                }
            },
            titleVisibility: .visible,
            presenting: removing
        ) { repo in
            let sources = installed(from: repo)
            Button(
                "Remove and its \(sources.count) installed source\(sources.count == 1 ? "" : "s")",
                role: .destructive
            ) {
                remove(repo, sources: sources.map(\.id))
            }
            Button("Remove, keep the sources") { remove(repo, sources: []) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Library titles from these sources stay in your library.")
        }
    }

    private func load() async {
        repos = await ((try? app.media.manager.repositories()) ?? []).map(MediaSourceRepoRecordSummary.init)
    }

    private func add() {
        switch MediaRepoInput.validate(text, existing: repos.map(\.url)) {
        case let .failure(problem):
            message = MediaRepoInput.message(problem)
            Haptics.play(.warning)
        case let .success(url):
            refusedKind = nil
            if let kind = RepositoryLinkCheck.kind(url: url.absoluteString) {
                refuse(kind)
                return
            }
            adding = true
            message = nil
            Task {
                defer { adding = false }
                do {
                    let index = try await app.media.manager.addRepository(url)
                    text = ""
                    let count = index.entries.count
                    message = "Added \(index.name): \(count) source\(count == 1 ? "" : "s")."
                    Haptics.play(.success)
                    await load()
                    onChange()
                } catch let error as URLError {
                    message = error.localizedDescription
                    Haptics.play(.failure)
                } catch {
                    await refuse(RepositoryLinkCheck.kind(url: url.absoluteString, body: Self.body(of: url)))
                }
            }
        }
    }

    /// Explains why the link can't be added.
    private func refuse(_ kind: RepositoryLinkCheck.Kind) {
        refusedKind = kind
        message = RepositoryLinkCheck.message(kind, field: .media)
        Haptics.play(.failure)
    }

    /// What the link serves, fetched again to explain a failed add; nil for an error status.
    private static func body(of url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true
        else { return nil }
        return data
    }

    private func installed(from repo: MediaSourceRepoRecordSummary) -> [MediaHub.SourceSummary] {
        app.media.installed.filter { ManageSourcesLogic.sameRepository($0.repository.absoluteString, repo.url) }
    }

    private func askToRemove(_ repo: MediaSourceRepoRecordSummary) {
        if installed(from: repo).isEmpty {
            remove(repo, sources: [])
        } else {
            removing = repo
        }
    }

    private func remove(_ repo: MediaSourceRepoRecordSummary, sources: [Int64]) {
        removing = nil
        guard let url = URL(string: repo.url) else { return }
        Task {
            for id in sources {
                try? await app.media.manager.uninstall(id)
            }
            if !sources.isEmpty {
                await app.media.refresh()
            }
            try? await app.media.manager.removeRepository(url)
            await load()
            onChange()
        }
    }
}

/// A `media_source_repo` row for the list.
struct MediaSourceRepoRecordSummary: Identifiable, Hashable {
    let url: String
    let name: String
    let kind: String

    var id: String {
        url
    }

    init(_ record: MediaSourceRepoRecord) {
        url = record.url
        name = record.name
        kind = record.kind
    }
}

/// Search on the Sources page only.
private struct SourcesSearch: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, prompt: "Search sources")
        } else {
            content
        }
    }
}
