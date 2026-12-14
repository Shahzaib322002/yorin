import SwiftUI

/// Browse sources: the installed manga sources (each opens its listing), the repositories they come from, and where
/// to add a repository. Android TV reuses the phone's Browse; this is its tvOS-native form.
struct TVMangaBrowseView: View {
    @Environment(TVModel.self) private var app
    @Environment(\.tvOpen) private var open
    @State private var adding = false
    @State private var pickedRepo: String?

    private var hub: TVMangaHub {
        app.manga
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space5) {
                TVHeader(title: "Browse sources", subtitle: "Pick a source to see what is popular, new, or search it.")
                if !hub.started {
                    VStack(spacing: TVTheme.space2) {
                        ForEach(0 ..< 3, id: \.self) { _ in TVListRowSkeleton() }
                    }
                } else {
                    sources
                    repositories
                }
            }
            .padding(.leading, TVTheme.safeSide)
            .padding(.trailing, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1700, alignment: .leading)
        }
        .background(TVTheme.background.ignoresSafeArea())
        .task { await hub.start() }
        .fullScreenCover(isPresented: $adding) {
            TVMangaAddRepoView { adding = false }.environment(app)
        }
        .confirmationDialog(
            pickedRepo.flatMap { URL(string: $0)?.host } ?? "",
            isPresented: Binding(get: { pickedRepo != nil }, set: {
                if !$0 {
                    pickedRepo = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Browse") {
                if let pickedRepo {
                    open(TVItem.mangaRoute(.mangaRepo(pickedRepo), title: URL(string: pickedRepo)?.host ?? ""))
                }
            }
            Button("Remove repository", role: .destructive) {
                if let pickedRepo {
                    hub.removeRepository(pickedRepo)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        #if DEBUG
        .task {
            guard TVSeed.enabled else { return }
            switch TVSeed.page {
            case "manga-add-repo": adding = true
            default: break
            }
        }
        #endif
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            TVSectionTitle(text: "Installed sources")
            if hub.sources.isEmpty {
                TVNote(
                    text: "No manga sources yet. Add a repository below, then install sources from it.",
                    systemImage: "books.vertical"
                )
            }
            ForEach(hub.sources) { source in
                TVListRow(
                    id: "mangasource.\(source.id)",
                    title: source.name,
                    detail: source.detail,
                    trailing: "Browse",
                    badge: source.nsfw ? "18+" : nil,
                    first: source.id == hub.sources.first?.id
                ) { open(TVItem.mangaRoute(.mangaSource(source.id), title: source.name)) }
            }
        }
        .focusSection()
    }

    private var repositories: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            TVSectionTitle(text: "Repositories")
            ForEach(hub.repositories, id: \.self) { text in
                TVListRow(
                    id: "mangarepo.\(text)",
                    title: URL(string: text)?.host ?? text,
                    detail: text,
                    trailing: "Open"
                ) { pickedRepo = text }
            }
            TVListRow(
                id: "mangarepo.add",
                title: "Add a repository",
                detail: "By its address: an extension index or an Aidoku source list",
                systemImage: "plus.circle",
                first: hub.sources.isEmpty
            ) { adding = true }
            TVNote(
                text: "Yorin ships with no sources. Add only repositories you trust.",
                systemImage: "info.circle"
            )
        }
        .focusSection()
    }
}

/// "Add a repository": one address field, a check that fetches it, what was found, and the button that adds it.
struct TVMangaAddRepoView: View {
    let close: () -> Void
    @Environment(TVModel.self) private var app
    @State private var address = ""
    @State private var phase = Phase.idle

    enum Phase: Equatable {
        case idle
        case checking
        case found(kind: String, count: Int)
        case failed(String)
        case done(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TVTheme.space4) {
            Text("Add a manga repository")
                .font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
            Text("Type the repository's address. Yorin lists the sources it offers, and you choose which to install.")
                .font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            TextField("https://example.com/index.json", text: $address)
                .font(TVTheme.Fonts.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .onSubmit { Task { await check() } }
                .disabled(phase == .checking)
            result
            HStack(spacing: TVTheme.space3) {
                primary
                Button(isDone ? "Done" : "Cancel", action: close).tvFocusable("add.close")
            }
        }
        .padding(TVTheme.space6)
        .frame(maxWidth: 1400, maxHeight: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background(TVTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onChange(of: address) {
            if phase != .idle, !isDone {
                phase = .idle
            }
        }
        #if DEBUG
        .task {
            guard TVSeed.enabled, let sample = TVSeed.value("-tvAddress") else { return }
            address = sample
            try? await Task.sleep(for: .milliseconds(400))
            if CommandLine.arguments.contains("-tvAddCheck") {
                phase = .found(kind: "JavaScript extensions", count: TVMangaSeed.offers.count)
            }
        }
        #endif
    }

    private var isDone: Bool {
        if case .done = phase {
            return true
        }
        return false
    }

    @ViewBuilder
    private var primary: some View {
        switch phase {
        case .found:
            Button("Add repository") { add() }
                .buttonStyle(TVPrimaryButtonStyle()).tvFocusable("add.confirm")
        case .done:
            EmptyView()
        default:
            Button(phase == .checking ? "Checking…" : "Check address") { Task { await check() } }
                .buttonStyle(TVPrimaryButtonStyle())
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || phase == .checking)
                .tvFocusable("add.check")
        }
    }

    @ViewBuilder
    private var result: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: TVTheme.space2) {
                ProgressView()
                Text("Looking it up…").font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            }
        case let .found(kind, count):
            VStack(alignment: .leading, spacing: 6) {
                Text("\(count) \(kind)").font(TVTheme.Fonts.rowTitle).foregroundStyle(TVTheme.text)
                Text("Found at this address.").font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
            }
            .padding(TVTheme.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: TVTheme.cornerRadius).fill(TVTheme.surface))
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(TVTheme.Fonts.body).foregroundStyle(Color.orange).frame(maxWidth: 1300, alignment: .leading)
        case let .done(message):
            Label(message, systemImage: "checkmark.circle.fill")
                .font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.text)
        }
    }

    private func check() async {
        guard let url = app.manga.normalizedRepository(address) else {
            phase = .failed("That does not look like a web address.")
            return
        }
        phase = .checking
        do {
            let index = try await app.manga.fetchIndex(url, reload: true)
            phase = .found(kind: index.kindName, count: index.count)
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    private func add() {
        guard let url = app.manga.normalizedRepository(address) else { return }
        app.manga.addRepository(url)
        phase = .done("Added. Open it to install sources.")
    }
}

/// One repository's sources: install, update or remove each.
struct TVMangaRepoView: View {
    let address: String
    @Environment(TVModel.self) private var app
    @State private var model = TVMangaRepoModel()
    @State private var chosen: TVMangaOffer?

    private var url: URL {
        URL(string: address) ?? URL(fileURLWithPath: "/")
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                TVHeader(title: url.host ?? "Repository", subtitle: address)
                switch model.phase {
                case .loading:
                    ForEach(0 ..< 5, id: \.self) { _ in TVListRowSkeleton() }
                case let .failed(message):
                    TVInlineError(message: message) { Task { await model.load(url: url, hub: app.manga) } }
                case let .ready(offers):
                    if offers.isEmpty {
                        TVNote(text: "This repository lists no sources.", systemImage: "tray")
                    }
                    ForEach(offers) { offer in
                        TVListRow(
                            id: "offer.\(offer.id)",
                            title: offer.name,
                            detail: offer.detail,
                            trailing: trailing(offer),
                            badge: offer.nsfw ? "18+" : nil,
                            first: offer.id == offers.first?.id
                        ) { chosen = offer }
                    }
                }
            }
            .padding(.horizontal, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1700, alignment: .leading)
            .focusSection()
        }
        .background(TVTheme.background.ignoresSafeArea())
        .task { await model.load(url: url, hub: app.manga) }
        .confirmationDialog(
            chosen?.name ?? "",
            isPresented: Binding(get: { chosen != nil }, set: {
                if !$0 {
                    chosen = nil
                }
            }),
            titleVisibility: .visible,
            presenting: chosen
        ) { offer in
            switch offer.state {
            case .available:
                Button("Install") { Task { await model.install(offer, url: url, hub: app.manga) } }
            case .update:
                Button("Update") { Task { await model.install(offer, url: url, hub: app.manga) } }
                Button("Remove", role: .destructive) { Task { await model.remove(offer, hub: app.manga) } }
            case .installed:
                Button("Remove", role: .destructive) { Task { await model.remove(offer, hub: app.manga) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Yorin", isPresented: Binding(get: { model.notice != nil }, set: {
            if !$0 {
                model.notice = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
    }

    private func trailing(_ offer: TVMangaOffer) -> String {
        if model.busy.contains(offer.id) {
            return "Working…"
        }
        return switch offer.state {
        case .available: "Install"
        case .installed: "Installed"
        case .update: "Update"
        }
    }
}
