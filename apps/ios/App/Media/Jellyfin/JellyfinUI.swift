import MediaCore
import SwiftUI

/// A server's 36 pt tile (corner 9): the server glyph on the kind's colour.
struct MediaServerIcon: View {
    let kind: JellyfinServerKind
    var size: CGFloat = 36

    var body: some View {
        LibraryServerIcon(kind: LibraryServerKind(kind), size: size)
    }
}

/// A server row: icon, name, "Jellyfin · host · user" (or the signed-out line in orange).
struct MediaServerRow: View {
    let server: JellyfinServerRecord
    var iconSize: CGFloat = 36

    @Environment(AppModel.self) private var app

    var body: some View {
        let signedIn = app.media.jellyfin.isSignedIn(server)
        HStack(spacing: 12) {
            MediaServerIcon(kind: server.kind, size: iconSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).lineLimit(1)
                Text(signedIn ? server.subtitle : "Signed out · add it again to sign in")
                    .font(.caption)
                    .foregroundStyle(signedIn ? .secondary : Color.orange)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 44)
    }
}

/// Extensions & Add-ons › Servers, as list sections: a full-width tinted Add server button, then the servers (swipe
/// to remove, with a confirmation). The Add sheet is presented by the page that owns the List (`adding`).
struct MediaServersSections: View {
    @Environment(AppModel.self) private var app
    @Binding var adding: Bool
    @State private var removing: JellyfinServerRecord?

    var body: some View {
        let hub = app.media.jellyfin
        Section {
            Button {
                adding = true
            } label: {
                Label("Add server", systemImage: "plus")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            if hub.servers.isEmpty {
                Text("Watch the movies and shows on your own Jellyfin or Emby server.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(hub.servers) { server in
                NavigationLink(value: Route.mediaServer(sourceID: server.sourceID)) {
                    MediaServerRow(server: server)
                }
                .swipeActions {
                    Button("Remove", role: .destructive) { removing = server }
                }
                .contextMenu {
                    Button("Remove server", systemImage: "trash", role: .destructive) { removing = server }
                }
            }
        } header: {
            Text("Your servers")
        } footer: {
            Text(
                "Yorin talks only to your server. Your password isn't stored; the sign-in token stays in the Keychain."
            )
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
            Text("Titles in your library stay.")
        }
    }
}

/// Add server: Jellyfin / Emby (address, username and password, then Sign in), a shared folder (WebDAV or SMB:
/// address, optional account; checked by listing its top folder), or a Suwayomi server for manga (name, address,
/// optional Basic auth account; Test connection asks the server its version).
struct MediaServerAddSheet: View {
    enum Kind: String, CaseIterable, Identifiable {
        case jellyfin = "Jellyfin / Emby"
        case webdav = "WebDAV"
        case smb = "SMB"
        case suwayomi = "Suwayomi"

        var id: String {
            rawValue
        }
    }

    /// What the sheet opens with (Library's "sign in again" fills in the server's address and user).
    struct Prefill: Identifiable {
        let id = UUID()
        var kind = Kind.jellyfin
        var address = ""
        var username = ""
        var name = ""
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind
    @State private var address: String
    @State private var username: String
    @State private var password = ""
    @State private var name: String
    @State private var signingIn = false
    @State private var testing = false
    @State private var tested: String?
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field {
        case name, address, username, password
    }

    init(prefill: Prefill = Prefill()) {
        _kind = State(initialValue: prefill.kind)
        _address = State(initialValue: prefill.address)
        _username = State(initialValue: prefill.username)
        _name = State(initialValue: prefill.name)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Kind", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if kind == .suwayomi {
                        SuwayomiExplainer()
                        field("Name (optional)", text: $name, field: .name, content: .name)
                    } else {
                        Text(intro)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    field(
                        kind == .webdav || kind == .smb ? "Folder address" : "Server address",
                        text: $address,
                        field: .address,
                        content: .URL
                    )
                    field(
                        kind == .jellyfin ? "Username" : "Username (optional)",
                        text: $username,
                        field: .username,
                        content: .username
                    )
                    field("Password", text: $password, field: .password, content: .password)
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if let tested, kind == .suwayomi {
                        Label(tested, systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                    if kind == .suwayomi {
                        Button {
                            Task { await testConnection() }
                        } label: {
                            Group {
                                if testing {
                                    ProgressView()
                                } else {
                                    Text("Test connection").font(.body.weight(.semibold))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .disabled(testing || address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Button {
                        Task { await signIn() }
                    } label: {
                        Group {
                            if signingIn {
                                ProgressView()
                            } else {
                                Text(primaryTitle)
                                    .font(.body.weight(.semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(
                        signingIn || address.trimmingCharacters(in: .whitespaces).isEmpty
                            || (kind == .jellyfin && username.isEmpty)
                    )
                    Text(example)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .themedBackground()
            .navigationTitle("Add server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focus = address.isEmpty ? .address : .password }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
    }

    private var primaryTitle: String {
        switch kind {
        case .jellyfin: "Sign in"
        case .webdav, .smb: "Add shared folder"
        case .suwayomi: "Add server"
        }
    }

    private var intro: String {
        switch kind {
        case .jellyfin: "Sign in to your Jellyfin or Emby server. Emby works too, with the same details."
        case .webdav: "A WebDAV shared folder on your NAS or computer. Its password stays in the Keychain."
        case .smb: "A Windows (SMB) shared folder on your NAS or computer. Its password stays in the Keychain."
        case .suwayomi: SuwayomiHub.explainer
        }
    }

    private var example: String {
        switch kind {
        case .jellyfin: "For example 192.168.1.20:8096 or https://media.example.com."
        case .webdav: "For example https://nas.local:5006/video or 192.168.1.20/dav."
        case .smb: "For example nas.local/Media or smb://192.168.1.20/Videos/Movies."
        case .suwayomi: "For example 192.168.1.20:4567 or http://my-pc.tailnet.ts.net:4567. Username and password "
            + "only if the server has Basic auth on."
        }
    }

    private func field(
        _ title: String,
        text: Binding<String>,
        field: Field,
        content: UITextContentType
    ) -> some View {
        Group {
            if field == .password {
                SecureField(title, text: text)
            } else {
                TextField(title, text: text)
                    .keyboardType(field == .address ? .URL : .default)
            }
        }
        .textContentType(content)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .focused($focus, equals: field)
        .submitLabel(field == .password ? .go : .next)
        .onSubmit {
            switch field {
            case .name: focus = .address
            case .address: focus = .username
            case .username: focus = .password
            case .password: Task { await signIn() }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func testConnection() async {
        guard !testing else { return }
        testing = true
        error = nil
        tested = nil
        defer { testing = false }
        do {
            let about = try await app.suwayomi.test(address: address, username: username, password: password)
            tested = "Connected to \(about.name) \(about.version)"
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func signIn() async {
        guard !signingIn else { return }
        signingIn = true
        error = nil
        defer { signingIn = false }
        do {
            switch kind {
            case .jellyfin:
                try await app.media.jellyfin.add(address: address, username: username, password: password)
            case .webdav:
                try await app.media.shares.add(kind: .webdav, address: address, username: username, password: password)
            case .smb:
                try await app.media.shares.add(kind: .smb, address: address, username: username, password: password)
            case .suwayomi:
                try await app.suwayomi.add(name: name, address: address, username: username, password: password)
            }
            Haptics.play(.success)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            Haptics.play(.failure)
        }
    }
}

/// Browse › Sources (Movies & TV): the servers, each opening its page.
struct MediaServersBrowseSection: View {
    @Environment(AppModel.self) private var app
    @Binding var removing: ServerRemovalTarget?

    var body: some View {
        let servers = app.media.jellyfin.servers
        if !servers.isEmpty {
            Section("Your servers") {
                ForEach(servers) { server in
                    NavigationLink(value: Route.mediaServer(sourceID: server.sourceID)) {
                        MediaServerRow(server: server, iconSize: 32)
                    }
                    .removeServerMenu(
                        ServerRemovalTarget(kind: .jellyfin(server.sourceID), name: server.name),
                        request: $removing
                    )
                }
            }
            .themedRows()
        }
    }
}

/// A server title as a poster that opens the show page; its context menu adds it to the library.
struct MediaServerPoster: View {
    let sourceID: Int64
    let card: JellyfinCard
    /// Already saved in Yorin (Library's server chip marks those).
    var inLibrary = false

    @Environment(AppModel.self) private var app

    private var target: MediaTarget {
        MediaTarget(
            sourceID: sourceID,
            url: card.url,
            title: card.title,
            coverURL: card.posterURL,
            kind: card.kind == .movie ? .movie : .tv
        )
    }

    var body: some View {
        NavigationLink(value: Route.mediaDetail(target)) {
            MediaPosterCell(
                title: card.title,
                coverURL: card.posterURL,
                subtitle: card.caption ?? card.year.map(String.init),
                inLibrary: inLibrary
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Add to library", systemImage: "heart") {
                Task { await ServerLibraryAdder.add(target, app: app) }
            }
        }
    }
}

/// "Add to library" from a server page or a shared folder, without opening the show page: the title is stored the
/// way its show page stores it, then marked as a library entry.
@MainActor
enum ServerLibraryAdder {
    static func add(_ target: MediaTarget, app: AppModel) async {
        let model = MediaDetailModel(target: target)
        if model.isLocalVideo {
            await model.loadLocalVideo(app: app)
        } else if model.isShare {
            await model.loadShare(app: app)
        } else {
            await model.loadJellyfin(app: app)
        }
        guard model.media?.id != nil, model.error == nil else {
            Haptics.play(.failure)
            return
        }
        if model.inLibrary {
            Haptics.play(.success)
        } else {
            await model.toggleLibrary(database: app.database)
        }
    }
}

/// A server's page: a search field, Home (Continue watching, Next up, Recently added per library) and a poster grid
/// per library, paged as it scrolls.
struct MediaServerView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model = MediaServerModel()
    @State private var tab = MediaServerModel.home
    @State private var query = ""

    private static let columns = [GridItem(.adaptive(minimum: 112), spacing: 12, alignment: .top)]

    var body: some View {
        let server = app.media.jellyfin.server(sourceID)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !model.libraries.isEmpty, query.isEmpty {
                    CapsuleTabs(
                        items: [.init(id: MediaServerModel.home, title: "Home")]
                            + model.libraries.map { .init(id: $0.id, title: $0.name) },
                        selection: $tab
                    )
                }
                if let error = model.error {
                    RowFailedLine(title: error) { Task { await model.load(app: app, sourceID: sourceID) } }
                }
                if !query.isEmpty {
                    grid(model.results)
                    if model.searching {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if model.results.isEmpty {
                        Text("Nothing on \(server?.name ?? "this server") matches.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                } else if tab == MediaServerModel.home {
                    home
                } else {
                    library
                }
                if let server {
                    ServerRemoveRow(target: ServerRemovalTarget(kind: .jellyfin(sourceID), name: server.name)) {
                        dismiss()
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .themedBackground()
        .navigationTitle(server?.name ?? "Server")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search \(server?.name ?? "this server")")
        .task { await model.load(app: app, sourceID: sourceID) }
        .refreshable { await model.load(app: app, sourceID: sourceID) }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await model.search(query, app: app, sourceID: sourceID)
        }
        .task(id: tab) {
            if tab != MediaServerModel.home {
                await model.openLibrary(tab, app: app, sourceID: sourceID)
            }
        }
    }

    @ViewBuilder
    private var home: some View {
        if model.loading, model.rows.isEmpty {
            PosterRowSkeleton()
            PosterRowSkeleton()
        } else if model.rows.isEmpty, model.error == nil {
            ContentUnavailableView(
                "Nothing here yet",
                systemImage: "server.rack",
                description: Text("Movies and shows from this server's libraries show up here.")
            )
            .padding(.top, 40)
        }
        ForEach(model.rows) { row in
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: row.title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(row.cards, id: \.url) { card in
                            MediaServerPoster(sourceID: sourceID, card: card)
                                .frame(width: DiscoverMetrics.posterWidth)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder
    private var library: some View {
        let page = model.pages[tab]
        grid(page?.cards ?? []) { card in
            if card.url == page?.cards.last?.url {
                Task { await model.loadMore(tab, app: app, sourceID: sourceID) }
            }
        }
        if page == nil || page?.loading == true {
            ProgressView().frame(maxWidth: .infinity).padding()
        }
    }

    private func grid(_ cards: [JellyfinCard], onAppear: @escaping (JellyfinCard) -> Void = { _ in }) -> some View {
        LazyVGrid(columns: Self.columns, spacing: 16) {
            ForEach(cards, id: \.url) { card in
                MediaServerPoster(sourceID: sourceID, card: card).onAppear { onAppear(card) }
            }
        }
        .padding(.horizontal, 16)
    }
}

/// The server page's state.
@MainActor
@Observable
final class MediaServerModel {
    static let home = "home"

    struct Row: Identifiable {
        let id: String
        let title: String
        let cards: [JellyfinCard]
    }

    struct Page {
        var cards: [JellyfinCard] = []
        var total = Int.max
        var loading = false
    }

    var libraries: [JellyfinLibrary] = []
    var rows: [Row] = []
    var pages: [String: Page] = [:]
    var results: [JellyfinCard] = []
    var loading = false
    var searching = false
    var error: String?

    func load(app: AppModel, sourceID: Int64) async {
        loading = true
        defer { loading = false }
        do {
            let client = try app.media.jellyfin.client(sourceID)
            let libraries = try await client.libraries()
            async let resume = try? client.resume()
            async let nextUp = try? client.nextUp()
            var latest: [(JellyfinLibrary, [JellyfinCard])] = []
            for library in libraries {
                let cards = await (try? client.latest(library.id)) ?? []
                latest.append((library, cards))
            }
            let continuing = await resume ?? []
            let next = await nextUp ?? []
            var rows = [
                Row(id: "resume", title: "Continue watching", cards: continuing),
                Row(id: "nextup", title: "Next up", cards: next),
            ]
            rows += latest.map { Row(id: "latest:\($0.0.id)", title: "Recently added in \($0.0.name)", cards: $0.1) }
            self.libraries = libraries
            self.rows = rows.filter { !$0.cards.isEmpty }
            error = nil
            LibraryServerStatusStore.shared.markReachable(sourceID)
        } catch {
            self.error = error.localizedDescription
            LibraryServerStatusStore.shared.markFailed(sourceID, error: error)
        }
    }

    func openLibrary(_ id: String, app: AppModel, sourceID: Int64) async {
        guard pages[id] == nil else { return }
        pages[id] = Page()
        await loadMore(id, app: app, sourceID: sourceID)
    }

    func loadMore(_ id: String, app: AppModel, sourceID: Int64) async {
        guard var page = pages[id], !page.loading, page.cards.count < page.total else { return }
        page.loading = true
        pages[id] = page
        do {
            let client = try app.media.jellyfin.client(sourceID)
            let (cards, total) = try await client.library(id, start: page.cards.count)
            page.cards += cards.filter { card in !page.cards.contains { $0.url == card.url } }
            page.total = cards.isEmpty ? page.cards.count : total
        } catch {
            page.total = page.cards.count
            self.error = error.localizedDescription
        }
        page.loading = false
        pages[id] = page
    }

    func search(_ query: String, app: AppModel, sourceID: Int64) async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            results = []
            return
        }
        searching = true
        defer { searching = false }
        results = await (try? app.media.jellyfin.client(sourceID).search(term)) ?? []
    }
}
