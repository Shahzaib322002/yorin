// swiftlint:disable file_length type_body_length function_body_length line_length cyclomatic_complexity
import AixRuntime
import MangaCore
import MediaCore
import SourceRuntime
import SwiftUI

/// "Add": one box for everything. A pasted link is detected (`SourceLinks.detectLink`) and gets the one step it
/// needs: a repo shows a preview and a pick list (Add repo and install N), an add-on its catalogs, a server its
/// sign-in. The page that opened it reads again when it closes.
struct SourcesAddSheet: View {
    var initialLink = ""
    var onChanged: () -> Void = {}

    private enum Stage {
        case input
        case detecting
        case repo(RepoPreview)
        case addon(StremioAddonPreview)
        case server(ServerPreview)
        case message(String)
        /// A Mihon or Aniyomi link while extensions on this iPhone are off: the switch is needed.
        case needsExtensions(String)
    }

    private struct RepoPreview {
        let kind: SourceLinkKind
        let url: URL
        let name: String
        /// Checked by hash (true), not checked (false), or not applicable (nil).
        let signed: Bool?
        let items: [AvailableItem]
        let plugins: [NuvioRepositoryPreview]
        /// Other repositories of the same address that exist too; adding the repository adds them.
        var siblings: [Sibling] = []
    }

    /// A repository found beside the one pasted (its other index files), with how many sources it lists.
    private struct Sibling {
        let kind: SourceLinkKind
        let url: URL
        let count: Int

        var message: String {
            let noun = switch kind {
            case .mediaRepo: "anime and movie"
            case .novelRepo: "book"
            default: "manga"
            }
            return "This repository also has \(count) \(noun) source\(count == 1 ? "" : "s")"
        }
    }

    private struct ServerPreview {
        let kind: SourceLinkKind
        let url: URL
        let name: String
    }

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var link = ""
    @State private var stage = Stage.input
    @State private var pick = SourcePickState()
    @State private var working = false
    @State private var error: String?
    @State private var showInDiscover = true
    @State private var user = ""
    @State private var password = ""
    @State private var addingBookServer = false
    @State private var model = SourcesPageModel()
    /// A connected Yorin server that can take the pasted Mihon or CloudStream repository (`YorinServerHub.offer`).
    @State private var yorinOffer: YorinServerHub.RepoOffer?
    @State private var yorinAdded = false
    @State private var yorinAdding = false
    /// The pasted CloudStream repository's name and extensions, shown on the offer card.
    @State private var yorinPreview: YorinServerHub.RepoPreview?
    private var queue = SourceInstallQueue.shared
    /// Opens a Yorin server's page (where its CloudStream extensions are installed); the sheet closes first.
    private let openServer: ((Int64) -> Void)?
    private let openRepo: ((Int64, String) -> Void)?

    init(
        initialLink: String = "",
        onChanged: @escaping () -> Void = {},
        openServer: ((Int64) -> Void)? = nil,
        openRepo: ((Int64, String) -> Void)? = nil
    ) {
        self.openRepo = openRepo
        self.initialLink = initialLink
        self.onChanged = onChanged
        self.openServer = openServer
    }

    private var languages: [String] {
        SourceSections.sortedLanguages(preferences.enabledLanguages)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    field
                    switch stage {
                    case .input:
                        hint("One box for everything: repos, add-ons, plugin lists and servers. Yorin works out what "
                            + "the link is.")
                        takes
                    case .detecting:
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    case let .repo(preview):
                        repoView(preview)
                    case let .addon(preview):
                        addonView(preview)
                    case let .server(preview):
                        serverView(preview)
                    case let .needsExtensions(text):
                        Label(text, systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(20)
                        Button("Turn on extensions on this iPhone") {
                            Task {
                                await app.localExtensions.setEnabled(true)
                                await detect()
                            }
                        }
                        .buttonStyle(SourcesPrimaryButtonStyle())
                        .padding(.horizontal, 16)
                        .accessibilityIdentifier("sources.add.turnOnExtensions")
                    case let .message(text):
                        // A repository a Yorin server takes is described on its card instead.
                        if yorinOffer == nil {
                            Label(text, systemImage: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(20)
                            takes
                        }
                    }
                    if let yorinOffer {
                        yorinOfferCard(yorinOffer)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .themedBackground()
            .navigationTitle("Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
            .safeAreaInset(edge: .bottom) { buttons }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $addingBookServer) {
            if case let .server(preview) = stage {
                BookServerSheet(saved: {
                    onChanged()
                    dismiss()
                }, initialAddress: preview.url.absoluteString)
            }
        }
        .onAppear {
            #if DEBUG
                if SourcesDebugSample.scene == "add" {
                    link = "https://example.org/manga/index.min.json"
                    let preview = RepoPreview(
                        kind: .aidokuList, url: URL(string: link) ?? URL(fileURLWithPath: "/"), name: "Example Repo",
                        signed: true, items: SourcesDebugSample.addItems, plugins: []
                    )
                    stage = .repo(preview)
                    seedTicks()
                    return
                }
            #endif
            if link.isEmpty, !initialLink.isEmpty {
                link = initialLink
                Task { await detect() }
            }
        }
    }

    // MARK: Field

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(.secondary)
            TextField("Search, or paste any link", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { Task { await detect() } }
            Button(link.isEmpty ? "Paste" : "Check") {
                if link.isEmpty {
                    link = UIPasteboard.general.string ?? ""
                }
                Task { await detect() }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 46)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 22)
            .padding(.top, 10)
    }

    private var takes: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("THE SAME BOX ALSO TAKES")
            ChipFlow(spacing: 6, maxRows: 4) {
                ForEach(
                    [
                        "Manga repos", "Anime and movie repos", "Stremio add-ons", "Aidoku lists",
                        "Book plugin lists", "Nuvio and SkyStream", "OPDS book servers", "Jellyfin and Emby",
                        "Suwayomi",
                    ],
                    id: \.self
                ) { name in
                    Text(name)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: Repo

    private func repoView(_ preview: RepoPreview) -> some View {
        let groups = SourceGrouping.groupAvailable(
            preview.items.map { $0.grouping() }, languages: languages, order: .popular
        )
        let openSections = groups.sections.filter(\.open)
        let openCount = openSections.reduce(0) { $0 + $1.count }
        let foldedLanguages = groups.sections.count - openSections.count
        let previewIDs = openSections.flatMap { Array($0.ids.prefix(SourceGrouping.previewRows)) }.prefix(6)
        let byID = Dictionary(preview.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 0) {
            repoCard(preview, groups: groups)
            if !preview.siblings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(preview.siblings, id: \.url) { sibling in
                        Label(sibling.message, systemImage: "plus.circle.fill").font(.footnote.weight(.medium))
                    }
                    Text("Adding the repository adds these too.").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
            SourcesSectionLabel("PICK WHAT TO INSTALL") {
                Button("Select all \(openCount)") {
                    pick.ticked = Set(openSections.flatMap(\.ids))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.readableAccent(on: palette.background))
                .disabled(openCount == 0)
            }
            if !groups.sections.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(openSections, id: \.lang) { section in
                            languageChip("\(SourceSections.languageName(section.lang)) \(section.count)", on: true)
                        }
                        if foldedLanguages > 0 {
                            languageChip("+ \(foldedLanguages) language\(foldedLanguages == 1 ? "" : "s")", on: false)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 10)
            }
            VStack(spacing: 0) {
                ForEach(Array(previewIDs), id: \.self) { id in
                    if let item = byID[id] {
                        if id != previewIDs.first {
                            Divider().padding(.leading, 14)
                        }
                        pickRow(item)
                    }
                }
                if openCount > previewIDs.count || foldedLanguages > 0 {
                    Divider().padding(.leading, 14)
                    NavigationLink {
                        SourcesRepoPage(
                            title: preview.name,
                            subtitle: "\(preview.items.count) sources",
                            items: preview.items,
                            state: pick
                        ) { chosen in
                            queue.enqueue(chosen, app: app)
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Text(openCount > previewIDs.count
                                ? "\(openCount - previewIDs.count) more in these languages"
                                : "See the other languages")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                    }
                    .buttonStyle(.plain)
                }
                if previewIDs.isEmpty {
                    Text(preview.items.isEmpty ? "This repo lists no sources." : "Nothing in your languages. "
                        + "Open the list to see the others.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
            if groups.leftOut > 0 {
                hint(
                    "\(groups.leftOut) source\(groups.leftOut == 1 ? "" : "s") that don't run on this device left out."
                )
            }
            if preview.signed == false {
                hint("Unverified: Yorin can't check these sources' scripts. They run in their own sandbox, but only "
                    + "install sources you trust.")
            }
        }
    }

    private func languageChip(_ title: String, on: Bool) -> some View {
        Text(title)
            .font(.footnote.weight(on ? .semibold : .medium))
            .foregroundStyle(on ? Color(.systemBackground) : Color.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(on ? Color.primary : Color.primary.opacity(0.08), in: Capsule())
    }

    private func pickRow(_ item: AvailableItem) -> some View {
        Button { pick.toggle(item.id) } label: {
            HStack(spacing: 12) {
                SourceCheckbox(on: pick.ticked.contains(item.id))
                SourceIcon(name: item.name, url: item.iconURL, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                        if item.popular {
                            SourceKindBadge(text: "POPULAR")
                        }
                    }
                    Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(pick.ticked.contains(item.id) ? .isSelected : [])
    }

    private func repoCard(_ preview: RepoPreview, groups: SourceGroups) -> some View {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                SourceIcon(name: preview.name, url: nil, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.name).font(.headline)
                    Text("\(formatLabel(preview.kind)) · \(groups.total + groups.leftOut) sources")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ChipFlow(spacing: 6, maxRows: 2) {
                if let signed = preview.signed {
                    factChip(
                        signed ? "Signed" : "Unverified",
                        systemImage: signed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        tint: signed ? .green : .orange
                    )
                }
                factChip("Works on \(device)", systemImage: nil, tint: .secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sourcesCard()
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private func factChip(_ text: String, systemImage: String?, tint: Color) -> some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.caption2)
            }
            Text(text).font(.caption.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .frame(minHeight: 26)
        .background(tint.opacity(0.14), in: Capsule())
    }

    private func formatLabel(_ kind: SourceLinkKind) -> String {
        SourceRepoItem(url: "", name: "", kind: kind).formatLabel
    }

    // MARK: Add-on

    private func addonView(_ preview: StremioAddonPreview) -> some View {
        let manifest = preview.manifest
        let catalogs = manifest.catalogs.count
        var provides: [String] = []
        if manifest.resourceNames.contains(where: { $0.lowercased() == "stream" }) {
            provides.append("Streams")
        }
        if catalogs > 0 {
            provides.append("\(catalogs) catalog\(catalogs == 1 ? "" : "s")")
        }
        if manifest.resourceNames.contains(where: { $0.lowercased() == "subtitles" }) {
            provides.append("Subtitles")
        }
        return VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel("A STREMIO ADD-ON")
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    StremioAddonLogo(url: manifest.logo, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manifest.name).font(.headline)
                        Text(
                            "Add-on · \(manifest.types.map(TVDiscoverModel.typeName).joined(separator: " and ").lowercased())"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
                ChipFlow(spacing: 6, maxRows: 2) {
                    ForEach(provides, id: \.self) { factChip(
                        $0,
                        systemImage: nil,
                        tint: palette.readableAccent(on: palette.background)
                    ) }
                }
                if manifest.configurationRequired {
                    Label("This add-on needs setting up on its site first", systemImage: "gearshape.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if catalogs > 0 {
                    Toggle("Show its catalogs in Discover", isOn: $showInDiscover)
                        .tint(palette.primary)
                }
            }
            .padding(14)
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    // MARK: Server

    private func serverView(_ preview: ServerPreview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SourcesSectionLabel(label(preview.kind).uppercased())
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SourceIcon(name: preview.name, url: nil, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview.name).font(.headline)
                        Text("\(label(preview.kind)) · \(preview.url.host ?? preview.url.absoluteString)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if preview.kind != .opdsServer {
                    inputField(
                        preview.kind == .jellyfinServer ? "User" : "User (only if it has a password)",
                        text: $user,
                        secure: false
                    )
                    inputField("Password", text: $password, secure: true)
                } else {
                    Text("Book servers need their own sign-in details next.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private func label(_ kind: SourceLinkKind) -> String {
        switch kind {
        case .jellyfinServer: "A Jellyfin or Emby server"
        case .opdsServer: "An OPDS book server"
        default: "A Suwayomi server"
        }
    }

    private func inputField(_ title: String, text: Binding<String>, secure: Bool) -> some View {
        Group {
            if secure {
                SecureField(title, text: text)
            } else {
                TextField(title, text: text).textContentType(.username)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Buttons

    @ViewBuilder
    private var buttons: some View {
        switch stage {
        case let .repo(preview):
            let chosen = preview.items.filter { pick.ticked.contains($0.id) && !$0.installed && $0.runnable }
            let pluginCount = preview.plugins.isEmpty ? 0 : chosen.count
            VStack(spacing: 8) {
                Button {
                    Task { await addRepository(preview, install: true) }
                } label: {
                    if working {
                        ProgressView()
                    } else {
                        Text(chosen.isEmpty ? "Add repo" : "Add repo and install \(chosen.count)")
                    }
                }
                .buttonStyle(SourcesPrimaryButtonStyle())
                .disabled(working)
                .accessibilityLabel(pluginCount > 0 ? "Add repo and set up \(pluginCount)" : "")
                if !chosen.isEmpty {
                    Button("Only add the repo") { Task { await addRepository(preview, install: false) } }
                        .buttonStyle(SourcesSecondaryButtonStyle())
                        .disabled(working)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        case let .addon(preview):
            let replacing = app.media.stremio.replaced(by: preview) != nil
            bottom {
                Button { Task { await installAddon(preview) } } label: {
                    if working {
                        ProgressView()
                    } else {
                        Text(replacing ? "Update add-on" : "Install add-on")
                    }
                }
                .buttonStyle(SourcesPrimaryButtonStyle())
                .disabled(working)
            }
        case let .server(preview):
            bottom {
                Button { Task { await addServer(preview) } } label: {
                    if working {
                        ProgressView()
                    } else {
                        Text(preview.kind == .jellyfinServer ? "Sign in and add" : preview
                            .kind == .opdsServer ? "Continue" : "Add")
                    }
                }
                .buttonStyle(SourcesPrimaryButtonStyle())
                .disabled(working || (preview.kind == .jellyfinServer && user.isEmpty))
            }
        default:
            EmptyView()
        }
    }

    private func bottom(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
    }

    // MARK: Actions

    private func detect() async {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        error = nil
        pick = SourcePickState()
        yorinOffer = nil
        yorinAdded = false
        yorinPreview = nil
        stage = .detecting
        let lower = text.lowercased()
        let special = lower.hasPrefix("stremio://") || lower.hasPrefix("cloudstreamrepo:")
        var address = special ? nil : MediaRepoInput.normalize(text)
        if let blob = address.flatMap(RepositorySiblings.rawURL(forGitHubBlob:)) {
            address = blob
        }
        guard special || address != nil else {
            stage = .message("That doesn't look like a web address. " + Self.works)
            return
        }
        let body = if let address {
            await Self.fetchText(address)
        } else {
            nil as String?
        }
        var kind = SourceLinks.detectLink(address?.absoluteString ?? text, fetched: body)
        var siblingCandidates = address.map(RepositorySiblings.siblings(of:)) ?? []
        var target = address
        if kind == .unknown, let address {
            // A GitHub repository page: its raw index files on the default branch and on a branch named `repo`.
            let found = await Self.probeRepositories(RepositorySiblings.candidates(forGitHubPage: address))
            if let first = found.first {
                kind = first.kind
                target = first.url
                siblingCandidates = found.dropFirst().map { .init(kind: $0.kind, urls: [$0.url]) }
            } else if let probe = await Self.probeServer(address) {
                kind = probe
            }
        }
        // A CloudStream repository shows its card at once; the engine that runs it starts meanwhile.
        if kind == .skystreamRepo, await offerCloudStream(text) {
            return
        }
        do {
            try await open(kind, text: target?.absoluteString ?? text, address: target)
            await loadYorinOffer(text)
            if !siblingCandidates.isEmpty, let target {
                await attachSiblings(siblingCandidates, to: target)
            }
        } catch is CancellationError {
            stage = .input
        } catch {
            // Keep the spinner while a Yorin server (this iPhone's engine takes a few seconds to start) is asked:
            // a CloudStream link must not say "can't add" first and show its card later.
            let original = error.localizedDescription
            stage = .detecting
            await loadYorinOffer(text)
            if case .detecting = stage {
                stage = .message(original)
            }
        }
    }

    /// Shows a CloudStream repository's card without waiting for an engine: a connected server that runs
    /// CloudStream takes it, else this iPhone's engine, which starts now in the background (Add waits for it).
    /// False when the link isn't a CloudStream repository (a SkyStream one goes the usual way).
    private func offerCloudStream(_ text: String) async -> Bool {
        guard let found = await app.yorinServer.classifyRepository(text), found.kind == .cloudstream else {
            return false
        }
        var offer = app.yorinServer.quickCloudStreamOffer(url: found.url)
        if offer?.serverID == YorinServerHub.thisIPhonePending, !app.localExtensions.enabled {
            offer = nil
        }
        guard let offer else {
            stage = app.localExtensions.enabled ? .message(Self.cloudStreamUnavailable(app.localExtensions))
                : .needsExtensions("This is a CloudStream repository. Its extensions run on this iPhone, "
                    + "with Run extensions on this iPhone turned on.")
            return true
        }
        yorinOffer = offer
        stage = .message("")
        if offer.serverID == YorinServerHub.thisIPhonePending {
            let hub = app.yorinServer
            Task { _ = await hub.connectOnThisIPhone() }
        }
        yorinPreview = await YorinServerHub.cloudStreamPreview(found.url)
        return true
    }

    private func loadYorinOffer(_ text: String) async {
        let offer = await app.yorinServer.offer(for: text)
        if let offer, offer.kind == .cloudstream {
            yorinPreview = await YorinServerHub.cloudStreamPreview(offer.url)
        }
        yorinOffer = offer
        if offer == nil, case .detecting = stage,
           let found = await app.yorinServer.classifyRepository(text), found.kind == .cloudstream {
            stage = .message(Self.cloudStreamUnavailable(app.localExtensions))
        }
    }

    /// Why a CloudStream repository can't be added here: the beta is off, the runtime isn't ready, or the engine
    /// failed to start (with its reason).
    static func cloudStreamUnavailable(_ hub: LocalExtensionsHub) -> String {
        guard hub.enabled else {
            return "CloudStream repositories run on this iPhone: turn on Run extensions on this iPhone in "
                + "Settings \u{203A} Sources \u{203A} Manga, then add the link again."
        }
        if hub.download.isBusy {
            return "Updating extensions on this iPhone…"
        }
        if let error = hub.cloudStreamError {
            return "Extensions on this iPhone couldn't start the CloudStream engine (\(error)). Close the app "
                + "fully and open it again, then add the link again."
        }
        switch hub.runtime {
        case let .failed(error):
            return "The extension runtime on this iPhone couldn't start (\(error))."
        case .running:
            return YorinServerNoAnswer.message(isOnThisIPhone: true, serverName: "This iPhone", engine: .running).text
                + " Close the app fully and open it again, or try again in a moment."
        default:
            return "The extension runtime is still getting ready on this iPhone. Try again in a moment."
        }
    }

    /// The pasted Mihon or CloudStream repository, and the Yorin server that runs its extensions (this iPhone's
    /// CloudStream engine, or a connected server): what it is, what's in it, where it runs, Add, then Open.
    private func yorinOfferCard(_ offer: YorinServerHub.RepoOffer) -> some View {
        let engine = offer.kind == .mihon ? "Mihon" : "CloudStream"
        let onThisIPhone = offer.serverID == YorinServerHub.thisIPhonePending
            || app.yorinServer.server(offer.serverID)?.isOnThisIPhone == true
        let name = yorinPreview?.name ?? "\(engine) repository"
        let count = yorinPreview.map { "\($0.extensions.count) extension\($0.extensions.count == 1 ? "" : "s")" }
        let names = yorinPreview.map { preview in
            let shown = preview.extensions.prefix(4).joined(separator: ", ")
            return preview.extensions.count > 4 ? shown + " and \(preview.extensions.count - 4) more" : shown
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SourceIcon(name: name, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline).lineLimit(2)
                    HStack(spacing: 6) {
                        SourceKindBadge(text: engine.uppercased())
                        Text(count.map { "Repository · \($0)" } ?? "Repository")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let description = yorinPreview?.description {
                Text(description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            if let names, !names.isEmpty {
                Text(names).font(.subheadline).lineLimit(3)
            }
            Label(
                onThisIPhone ? "Its extensions run on this iPhone (beta)." :
                    "Its extensions run on \(offer.serverName).",
                systemImage: onThisIPhone ? "iphone" : "server.rack"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            if yorinAdded {
                Label(
                    offer.kind == .cloudstream ? "Added. Install its extensions from its list."
                        : "Added. Install its extensions on \(offer.serverName)'s page.",
                    systemImage: "checkmark.circle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
                if offer.kind == .cloudstream, let openRepo {
                    Button("Open \(name)") {
                        dismiss()
                        openRepo(offer.serverID, offer.url)
                    }
                    .buttonStyle(SourcesPrimaryButtonStyle())
                    .accessibilityIdentifier("sources.add.yorinServer.open")
                } else if let openServer {
                    Button("Open \(offer.serverName)") {
                        dismiss()
                        openServer(offer.serverID)
                    }
                    .buttonStyle(SourcesPrimaryButtonStyle())
                    .accessibilityIdentifier("sources.add.yorinServer.open")
                }
            } else if yorinAdding {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(offer.serverID == YorinServerHub.thisIPhonePending
                        ? "Starting CloudStream on this iPhone…" : "Adding…")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Button("Add repository") { Task { await addToYorinServer(offer) } }
                    .buttonStyle(SourcesPrimaryButtonStyle())
                    .accessibilityIdentifier("sources.add.yorinServer")
            }
        }
        .padding(16)
        .sourcesCard()
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    private func addToYorinServer(_ offer: YorinServerHub.RepoOffer) async {
        yorinAdding = true
        defer { yorinAdding = false }
        do {
            yorinOffer = try await app.yorinServer.add(offer)
            yorinAdded = true
            error = nil
            onChanged()
        } catch {
            self.error = offer.serverID == YorinServerHub.thisIPhonePending
                ? Self.cloudStreamUnavailable(app.localExtensions) : error.localizedDescription
        }
    }

    /// Looks for the other repositories beside the one on screen and lists the ones that exist.
    private func attachSiblings(_ candidates: [RepositorySiblings.Candidate], to primary: URL) async {
        let found = await Self.probeRepositories(candidates)
        var siblings: [Sibling] = []
        for entry in found {
            guard let preview = try? await repoPreview(entry.kind, address: entry.url, text: entry.url.absoluteString),
                  !preview.items.isEmpty else { continue }
            siblings.append(Sibling(kind: entry.kind, url: entry.url, count: preview.items.count))
        }
        guard !siblings.isEmpty, case var .repo(preview) = stage, preview.url == primary else { return }
        preview.siblings = siblings
        stage = .repo(preview)
    }

    private static let works = "Links that work: manga, anime, novel and plugin repos, Aidoku lists, Stremio add-ons, "
        + "and Jellyfin, Emby, OPDS or Suwayomi servers."

    private func open(_ kind: SourceLinkKind, text: String, address: URL?) async throws {
        switch kind {
        case .unsupported:
            let check = RepositoryLinkCheck.kind(url: text) ?? .unusable
            // Mihon and Aniyomi repositories (the shared check: index.min.json, repo.json, index.pb) run on this
            // iPhone when the beta switch is on (docs/ios-on-device-extensions.md, Layout): they join the Extension
            // repositories of Manga or Anime, like any other.
            let hub = app.localExtensions
            if hub.isInBuild, hub.enabled, let repo = try? await hub.addRepository(text) {
                let anime = repo.extensions.contains(where: \.isAnime) && !repo.extensions.contains { !$0.isAnime }
                stage = .message(
                    "Added \(repo.name) (\(repo.extensions.count) extensions). Install its extensions from "
                        + "Extension repositories under \(anime ? "Anime" : "Manga") in Settings › Sources."
                )
                onChanged()
                return
            }
            if hub.isInBuild, !hub.enabled, check != .unusable {
                stage = .needsExtensions("This is a Mihon or Aniyomi repository. Its extensions run on this iPhone, "
                    + "which needs extensions on this iPhone turned on.")
                return
            }
            stage = .message(RepositoryLinkCheck.message(check == .unusable ? .mihonManga : check, field: .manga))
        case .unknown:
            stage = .message("Yorin can't tell what this link is. " + Self.works)
        case .stremioAddon:
            stage = try await .addon(app.media.stremio.preview(text))
        case .jellyfinServer, .opdsServer, .suwayomiServer:
            guard let address else { return }
            stage = .server(.init(kind: kind, url: address, name: address.host ?? "Server"))
        default:
            guard let address else { return }
            stage = try await .repo(repoPreview(kind, address: address, text: text))
            seedTicks()
        }
    }

    private func repoPreview(_ kind: SourceLinkKind, address: URL, text: String) async throws -> RepoPreview {
        let name = URL(string: address.absoluteString).map(AppModel.repositoryLabel) ?? address.absoluteString
        switch kind {
        case .mangaRepo:
            let index = try await app.extensions.fetchIndex(from: address, reload: true)
            let installed = await Set(app.extensions.installedExtensions().map { "js:\($0.info.pkg)" })
            let items = index.map { AvailableItem(
                SourceEntry(origin: .javaScript($0, repository: address)),
                installed: installed.contains("js:\($0.pkg)"),
                hasUpdate: false
            ) }
            return RepoPreview(kind: kind, url: address, name: name, signed: true, items: items, plugins: [])
        case .aidokuList:
            let list = try await app.aidoku.fetchList(address, reload: true)
            let installed = await Set(app.aidoku.installedSources().map { "aix:\($0.entry.id)" })
            let items = list.sources.map { AvailableItem(
                SourceEntry(origin: .aidoku($0, list: address)),
                installed: installed.contains("aix:\($0.id)"),
                hasUpdate: false
            ) }
            return RepoPreview(kind: kind, url: address, name: list.name, signed: nil, items: items, plugins: [])
        case .mediaRepo:
            let index = try await app.media.manager.fetchIndex(address, reload: true)
            let installed = Set(app.media.installed.map(\.id))
            let items = index.entries.map { AvailableItem($0, installed: installed.contains($0.id), hasUpdate: false) }
            return RepoPreview(
                kind: kind,
                url: address,
                name: index.name.isEmpty ? name : index.name,
                signed: index.format == .shiori,
                items: items,
                plugins: []
            )
        case .novelRepo:
            let index = try await app.novels.manager.fetchIndex(address)
            let installed = Set(app.novels.installed.map(\.pluginID))
            let items = index.entries.map { AvailableItem(
                $0,
                installed: installed.contains($0.pluginID),
                hasUpdate: false
            ) }
            return RepoPreview(
                kind: kind,
                url: address,
                name: index.name.isEmpty ? name : index.name,
                signed: nil,
                items: items,
                plugins: []
            )
        case .nuvioRepo, .skystreamRepo:
            var previews: [NuvioRepositoryPreview] = []
            var failure: Error?
            for (_, result) in try await app.media.plugins.previews(text) {
                switch result {
                case let .success(preview): previews.append(preview)
                case let .failure(why): failure = why
                }
            }
            if previews.isEmpty {
                throw failure ?? RepositoryLinkCheckError.unusable
            }
            let items = previews.flatMap { preview in
                preview.manifest.providers.map { AvailableItem(provider: $0, repository: preview.url) }
            }
            // The label comes from what the repository actually is, not from its address.
            let actual: SourceLinkKind = previews.first?.manifest.format == "skystream" ? .skystreamRepo : .nuvioRepo
            return RepoPreview(
                kind: actual,
                url: address,
                name: previews.first?.manifest.name ?? name,
                signed: nil,
                items: items,
                plugins: previews
            )
        default:
            throw RepositoryLinkCheckError.unusable
        }
    }

    private enum RepositoryLinkCheckError: LocalizedError {
        case unusable

        var errorDescription: String? {
            RepositoryLinkCheck.message(.unusable, field: .plugins)
        }
    }

    /// Your languages' popular sources are ticked; a small repo ticks what is in your languages.
    private func seedTicks() {
        guard case let .repo(preview) = stage else { return }
        let groups = SourceGrouping.groupAvailable(preview.items.map { $0.grouping() }, languages: languages)
        let open = groups.sections.filter(\.open)
        let ticked = open.flatMap(\.ticked)
        let everything = open.flatMap(\.ids)
        pick.ticked = Set(ticked.isEmpty && everything.count <= 3 ? everything : ticked)
        if preview.kind == .nuvioRepo || preview.kind == .skystreamRepo {
            pick.ticked = Set(preview.items.filter(\.runnable).map(\.id))
        }
    }

    private func addRepository(_ preview: RepoPreview, install: Bool) async {
        working = true
        error = nil
        defer { working = false }
        let chosen = install ? preview.items.filter { pick.ticked.contains($0.id) && !$0.installed && $0.runnable } : []
        if preview.kind == .nuvioRepo || preview.kind == .skystreamRepo {
            for plugin in preview.plugins {
                await app.media.plugins.add(url: plugin.url, manifest: plugin.manifest, text: plugin.text)
            }
            if install {
                let wanted = Set(chosen.map(\.id))
                for item in preview.items where item.runnable && !wanted.contains(item.id) {
                    if case let .provider(repo, id) = item.origin {
                        app.media.plugins.setEnabled(repoURL: repo, id: id, false)
                    }
                }
            }
        } else if let message = await model.addRepository(
            preview.url,
            kind: preview.kind,
            app: app,
            preferences: preferences
        ) {
            error = message
            Haptics.play(.failure)
            return
        }
        // The repository's other index files, found when it was checked. A failure here doesn't undo the repository.
        for sibling in preview.siblings {
            _ = await model.addRepository(sibling.url, kind: sibling.kind, app: app, preferences: preferences)
        }
        queue.enqueue(chosen, app: app)
        Haptics.play(.success)
        onChanged()
        dismiss()
    }

    private func installAddon(_ preview: StremioAddonPreview) async {
        working = true
        defer { working = false }
        do {
            try await app.media.stremio.install(preview)
            if !showInDiscover {
                let discover = TVDiscoverPreferences.shared
                for catalog in preview.manifest.catalogs {
                    if let row = TvDiscoverRows.rowId(manifestID: preview.manifest.id, catalog: catalog),
                       !discover.hidden.contains(row) {
                        discover.toggle(row)
                    }
                }
            }
            Haptics.play(.success)
            onChanged()
            dismiss()
        } catch {
            self.error = error.localizedDescription
            Haptics.play(.failure)
        }
    }

    private func addServer(_ preview: ServerPreview) async {
        if preview.kind == .opdsServer {
            addingBookServer = true
            return
        }
        working = true
        error = nil
        defer { working = false }
        do {
            let address = preview.url.absoluteString
            if preview.kind == .jellyfinServer {
                try await app.media.jellyfin.add(address: address, username: user, password: password)
            } else {
                try await app.suwayomi.add(name: "", address: address, username: user, password: password)
            }
            Haptics.play(.success)
            onChanged()
            dismiss()
        } catch {
            self.error = error.localizedDescription
            Haptics.play(.failure)
        }
    }

    // MARK: Network

    /// What the link answers, as text; nil when it can't be fetched. The Add step needs only the first megabytes.
    nonisolated static func fetchText(_ url: URL) async -> String? {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/json, application/atom+xml, */*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await RepositoryRedirects.data(for: request),
              (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true,
              data.count < 8_000_000 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The first address of each candidate that answers like an index (JSON), in the candidates' order, probed in
    /// parallel with short timeouts and only the first bytes read.
    nonisolated static func probeRepositories(_ candidates: [RepositorySiblings.Candidate]) async
        -> [(kind: SourceLinkKind, url: URL)] {
        await withTaskGroup(of: (Int, URL?).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask {
                    for url in candidate.urls where await looksLikeIndex(url) {
                        return (index, url)
                    }
                    return (index, nil)
                }
            }
            var found: [Int: URL] = [:]
            for await (index, url) in group {
                if let url {
                    found[index] = url
                }
            }
            return candidates.indices.compactMap { index in found[index].map { (candidates[index].kind, $0) } }
        }
    }

    /// Whether `url` answers with JSON: a ranged GET of the first bytes, so a missing file or a page that answers
    /// everything with HTML is told apart without downloading a whole index.
    private nonisolated static func looksLikeIndex(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("bytes=0-255", forHTTPHeaderField: "Range")
        request.setValue("application/json, */*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await RepositoryRedirects.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, status == 200 || status == 206,
              let first = data.first(where: { !" \n\r\t".utf8.contains($0) }) else { return false }
        return first == UInt8(ascii: "[") || first == UInt8(ascii: "{")
    }

    /// A server's root address does not say what it is; Jellyfin and Emby answer a public info page.
    nonisolated static func probeServer(_ address: URL) async -> SourceLinkKind? {
        guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/System/Info/Public"
        parts.query = nil
        guard let probe = parts.url, let body = await fetchText(probe) else { return nil }
        let kind = SourceLinks.detectLink(address.absoluteString, fetched: body)
        return kind == .jellyfinServer ? kind : nil
    }
}
