import MangaData
import MediaCore
import MediaRuntime
import SwiftUI

/// Sources (design §8): the installed video sources and Stremio add-ons with their switches, and the repositories
/// they come from. Add an add-on or a repository by address; browse a repository to install or update. A source
/// that needs a WebView says "Needs a phone" and stays out of Play.
struct TVSourcesView: View {
    @Environment(TVModel.self) private var app
    @State private var model = TVSourcesModel()
    @State private var source: TVMedia.Source?
    @State private var addon: StremioAddonRecord?
    @State private var repo: MediaSourceRepoRecord?
    @State private var adding: TVAddKind?
    @State private var browsing: MediaSourceRepoRecord?
    @State private var server: JellyfinServerRecord?
    @State private var openServer: JellyfinServerRecord?
    @State private var addingServer = false
    @State private var failure: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space5) {
                TVHeader(
                    title: "Sources",
                    subtitle: "Where Yorin finds catalogs, details and streams."
                )
                switch model.phase {
                case .loading:
                    VStack(spacing: TVTheme.space2) {
                        ForEach(0 ..< 4, id: \.self) { _ in TVListRowSkeleton() }
                    }
                case let .failed(message):
                    TVInlineError(message: message) { Task { await model.load(app) } }
                case .loaded:
                    content
                }
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.trailing, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1700, alignment: .leading)
        }
        .modifier(TVRestoreFocus(target: model.phase == .loaded ? .item(firstRow) : nil))
        .task { await model.load(app) }
        .fullScreenCover(item: $adding) { kind in
            TVAddSourceView(kind: kind, model: model) { adding = nil }
                .environment(app)
        }
        .fullScreenCover(isPresented: $addingServer) {
            TVAddServerView { addingServer = false }.environment(app)
        }
        .navigationDestination(item: $openServer) { TVServerView(server: $0) }
        .navigationDestination(item: $browsing) { TVRepoView(repo: $0, model: model) }
        .confirmationDialog(
            source?.name ?? "",
            isPresented: Binding(get: { source != nil }, set: {
                if !$0 {
                    source = nil
                }
            }),
            titleVisibility: .visible,
            presenting: source
        ) { source in sourceActions(source) }
        .confirmationDialog(
            addonName(addon),
            isPresented: Binding(get: { addon != nil }, set: {
                if !$0 {
                    addon = nil
                }
            }),
            titleVisibility: .visible,
            presenting: addon
        ) { record in addonActions(record) }
        .confirmationDialog(
            repo.map { TVSourcesView.repoName($0) } ?? "",
            isPresented: Binding(get: { repo != nil }, set: {
                if !$0 {
                    repo = nil
                }
            }),
            titleVisibility: .visible,
            presenting: repo
        ) { record in
            Button("Browse") { browsing = record }
            Button("Remove repository", role: .destructive) { Task { await model.removeRepository(record, app: app) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            server?.name ?? "",
            isPresented: Binding(get: { server != nil }, set: {
                if !$0 {
                    server = nil
                }
            }),
            titleVisibility: .visible,
            presenting: server
        ) { record in
            Button("Open") { openServer = record }
            Button("Sign out and remove", role: .destructive) {
                Task { await app.servers.remove(record) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Yorin", isPresented: Binding(get: { failure != nil }, set: {
            if !$0 {
                failure = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        #if DEBUG
        .task {
            guard TVSeed.enabled else { return }
            switch TVSeed.page {
            case "add-addon": adding = .addon
            case "add-repo": adding = .repo
            case "add-server": addingServer = true
            case "server": openServer = TVSeed.serverRecord
            case "repo": browsing = TVSeed.repoRecord
            default: break
            }
        }
        #endif
    }

    /// Where focus starts: the first source, else the first add-on.
    private var firstRow: String {
        if let source = app.media.sources.first {
            return "source.\(source.id)"
        }
        return model.addons.isEmpty ? "sources.addAddon" : "addon.0"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        group("Video sources") {
            if app.media.sources.isEmpty {
                TVNote(
                    text: "No video sources yet. Add a repository below and install sources from it.",
                    systemImage: "film.stack"
                )
            }
            ForEach(app.media.sources) { source in
                TVListRow(
                    id: "source.\(source.id)",
                    title: source.name,
                    detail: sourceDetail(source),
                    trailing: source.disabled ? "Off" : "On",
                    badge: source.needsPhone ? "Needs a phone" : (model.updates.contains(source.id) ? "Update" : nil),
                    first: source.id == app.media.sources.first?.id
                ) { self.source = source }
            }
            if app.media.sources.contains(where: \.needsPhone) {
                TVNote(
                    text: "A source marked Needs a phone asks for a browser check that Apple TV can't show. It stays "
                        + "installed and works on your iPhone.",
                    systemImage: "iphone"
                )
            }
        }
        group("Add-ons") {
            ForEach(Array(model.addons.enumerated()), id: \.element.transportURL) { index, record in
                TVListRow(
                    id: "addon.\(index)",
                    title: StremioManifest.parse(record.manifestJSON)?.name ?? record.transportURL,
                    detail: Self.summary(StremioManifest.parse(record.manifestJSON)),
                    trailing: record.enabled ? "On" : "Off",
                    first: app.media.sources.isEmpty && index == 0
                ) { addon = record }
            }
            TVListRow(
                id: "sources.addAddon",
                title: "Add an add-on",
                detail: "By its manifest address",
                systemImage: "plus.circle"
            ) { adding = .addon }
        }
        group("Repositories") {
            ForEach(Array(model.repos.enumerated()), id: \.element.url) { index, record in
                TVListRow(
                    id: "repo.\(index)",
                    title: Self.repoName(record),
                    detail: MediaRepoInput.formatLabel(record.kind),
                    trailing: "Browse"
                ) { repo = record }
            }
            TVListRow(
                id: "sources.addRepo",
                title: "Add a repository",
                detail: "By its address",
                systemImage: "plus.circle"
            ) { adding = .repo }
        }
        group("Media servers") {
            ForEach(app.servers.servers) { record in
                TVListRow(
                    id: "server.\(record.sourceID)",
                    title: record.name,
                    detail: record.subtitle,
                    trailing: "Open",
                    systemImage: "externaldrive.connected.to.line.below",
                    badge: app.servers.isSignedIn(record) ? nil : "Signed out"
                ) { server = record }
            }
            if app.servers.servers.isEmpty {
                TVNote(text: "Watch your own library from a Jellyfin or Emby server.", systemImage: "externaldrive")
            }
            TVListRow(
                id: "sources.addServer",
                title: "Add a server",
                detail: "Jellyfin or Emby, with a user name and password",
                systemImage: "plus.circle"
            ) { addingServer = true }
        }
        TVNote(
            text: "You can also add sources on your iPhone and send them with Settings › Send to TV.",
            systemImage: "iphone"
        )
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            TVSectionTitle(text: title)
            content()
        }
        .focusSection()
    }

    @ViewBuilder
    private func sourceActions(_ source: TVMedia.Source) -> some View {
        Button(source.disabled ? "Turn on" : "Turn off") { app.media.setEnabled(source.id, source.disabled) }
        if model.updates.contains(source.id) {
            Button("Update") { Task { await update(source) } }
        }
        Button("Remove", role: .destructive) {
            Task {
                do { try await model.uninstall(source.id, app: app) } catch { failure = TVPlayerModel.text(error) }
            }
        }
        Button("Cancel", role: .cancel) {}
    }

    @ViewBuilder
    private func addonActions(_ record: StremioAddonRecord) -> some View {
        Button(record.enabled ? "Turn off" : "Turn on") {
            Task { await model.setEnabled(record, !record.enabled, app: app) }
        }
        if !StremioDefaults.isDefault(record.transportURL) {
            Button("Remove", role: .destructive) { Task { await model.remove(record, app: app) } }
        }
        Button("Cancel", role: .cancel) {}
    }

    private func update(_ source: TVMedia.Source) async {
        do {
            let catalog = try await app.media.manager.catalog(reload: true)
            guard let entry = catalog.updates.first(where: { $0.id == source.id })?.entry else { return }
            try await model.install(entry, app: app)
        } catch {
            failure = TVPlayerModel.text(error)
        }
    }

    // MARK: Text

    private func addonName(_ record: StremioAddonRecord?) -> String {
        record.flatMap { StremioManifest.parse($0.manifestJSON)?.name } ?? ""
    }

    static func typeName(_ type: String) -> String {
        type.lowercased() == "tv" ? "TV" : type.capitalized
    }

    static func repoName(_ repo: MediaSourceRepoRecord) -> String {
        repo.name.isEmpty ? (URL(string: repo.url)?.host ?? repo.url) : repo.name
    }

    private func sourceDetail(_ source: TVMedia.Source) -> String {
        let language = source.lang == "all" || source.lang == "multi" ? "Multi"
            : (Locale.current.localizedString(forLanguageCode: source.lang) ?? source.lang)
        let types = source.types.map(TVSourcesView.typeName).joined(separator: ", ")
        return [language, types].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    static func summary(_ manifest: StremioManifest?) -> String {
        guard let manifest else { return "Couldn't read this add-on" }
        let catalogs = manifest.catalogs.isEmpty ? [] : ["\(manifest.catalogs.count) catalogs"]
        let resources = ["meta", "stream", "subtitles"].filter { manifest.serves(resource: $0) }
            .map { $0 == "meta" ? "Show info" : $0.capitalized }
        return (catalogs + resources).joined(separator: "  ·  ")
    }
}

enum TVAddKind: String, Identifiable {
    case addon, repo

    var id: String {
        rawValue
    }
}
