// swiftlint:disable file_length type_body_length function_body_length
import MangaCore
import SourceRuntime
import SwiftUI

/// Settings › Sources: everything in one place, one section per type that is on (Manga, Anime, Movies & TV,
/// Books). Each lists its repositories, add-ons, servers and catalogs and where to add one; below them, what is
/// the same for every type. Search covers every source, the chips jump to a type, and Update all sits on top.
struct SettingsSourcesPage: View {
    private struct Entry: Identifiable {
        let id: String
        let item: SourceListItem
    }

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sourcesAccountSetup) private var accountSetup
    @State private var query: String
    @State private var addRequest: BrowseSourcesView.AddRequest?
    @State private var detail: SourceListItem?
    @State private var removingRepo: CloudStreamRepoTarget?
    @State private var choosingLanguages = false
    @State private var pendingUnverified: AvailableItem?
    @State private var jumped = false
    @State private var reordering = false
    @State private var removingServer: ServerRemovalTarget?
    #if DEBUG
        @State private var debugRepo = false
        @State private var debugLocalRepo: String?
    #endif
    private let model = SourcesPageModel.shared
    private var queue = SourceInstallQueue.shared
    private var modes = MediaModeStore.shared
    private let jump: ExtensionsTab
    /// In a sheet (onboarding) it has Done; pushed, Back.
    private let showsDone: Bool

    init(jump: ExtensionsTab = .all, query: String = "", showsDone: Bool = false) {
        self.jump = jump
        _query = State(initialValue: query)
        self.showsDone = showsDone
    }

    private var tabs: [ExtensionsTab] {
        SourcesLogic.sectionTabs(modes: modes.visibleModes)
    }

    private var candidates: [SourcesLogic.Candidate] {
        model.available.map(\.candidate)
    }

    private var repos: [SourcesLogic.Repo] {
        model.repos.map { SourcesLogic.Repo(url: $0.url, name: $0.name, tab: $0.tab) }
    }

    private func matches(_ name: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || name.localizedCaseInsensitiveContains(text)
    }

    // MARK: Body

    var body: some View {
        let items = model.installedItems(app: app)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sources").font(.largeTitle.weight(.heavy))
                        Text("Where each type of title comes from").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    searchField
                    chips(proxy)
                    updates
                    queueStatus
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        ForEach(tabs, id: \.self) { tab in
                            section(tab, items: items).id(tab)
                        }
                        forEveryType
                    } else {
                        results(items)
                    }
                }
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .task {
                guard !jumped, jump != .all, jump != tabs.first, tabs.contains(jump) else { return }
                jumped = true
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation { proxy.scrollTo(jump, anchor: .top) }
            }
        }
        .themedBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { addRequest = BrowseSourcesView.AddRequest(link: "") } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.onPrimary)
                        .frame(width: 32, height: 32)
                        .background(palette.primary, in: Circle())
                }
                .accessibilityLabel("Add")
                .accessibilityIdentifier("sources-add")
            }
        }
        .refreshable {
            Haptics.play(.press)
            await model.load(app: app, preferences: preferences, reload: true)
        }
        .cloudStreamRepoRemoval($removingRepo)
        .sheet(item: $addRequest) { request in
            SourcesAddSheet(
                initialLink: request.link,
                onChanged: { Task { await model.load(app: app, preferences: preferences) } },
                openServer: { id in
                    addRequest = nil
                    navigate(.yorinServer(id: id))
                },
                openRepo: { serverID, url in
                    addRequest = nil
                    navigate(.cloudStreamRepo(serverID: serverID, url: url))
                }
            )
        }
        .sheet(item: $detail) { item in
            SourceSheet(
                item: item,
                update: model.updates.first { $0.id == item.id },
                libraryTitles: item.sourceIDs.reduce(0) { $0 + (model.libraryCounts[$1] ?? 0) }
            ) {
                Task { await model.remove(item, app: app, preferences: preferences) }
            }
        }
        .sheet(isPresented: $choosingLanguages) { SourcesLanguagesSheet(available: model.available) }
        .sheet(isPresented: $reordering) { AddonOrderSheet() }
        .task {
            await app.media.start()
            await model.load(app: app, preferences: preferences)
        }
        .onChange(of: queue.finished) { Task { await model.reloadInstalled(app: app, preferences: preferences) } }
        .alert(
            "Install an unverified source?",
            isPresented: Binding { pendingUnverified != nil } set: {
                if !$0 {
                    pendingUnverified = nil
                }
            }
        ) {
            Button("Install") {
                if let item = pendingUnverified {
                    queue.enqueue([item], app: app)
                }
                pendingUnverified = nil
            }
            Button("Cancel", role: .cancel) { pendingUnverified = nil }
        } message: {
            Text("This source comes from a repo \(Brand.name) doesn't check. Its script runs in its own sandbox, "
                + "but only install sources you trust.")
        }
        .serverRemovalDialog($removingServer)
        .accessibilityIdentifier("settings.sources.page")
        #if DEBUG
            .navigationDestination(isPresented: $debugRepo) {
                RepositoryPage(url: SourcesDebugSample.repos.first?.url ?? "", tab: .manga)
            }
            .navigationDestination(item: $debugLocalRepo) { RepositoryPage(url: $0, tab: .manga) }
            .task {
                // `-repo-demo` (with `-local-extensions-demo <link> sources`): opens the first repository added on
                // this iPhone. `-repo-query <text>` and `-repo-status installed|updates|notInstalled` preset the page.
                guard ProcessInfo.processInfo.arguments.contains("-repo-demo") else { return }
                for _ in 0 ..< 240 where app.localExtensions.repositories.isEmpty {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                try? await Task.sleep(for: .milliseconds(1500))
                debugLocalRepo = app.localExtensions.repositories.first?.url
            }
            .task {
                guard SourcesDebugSample.open == "repo" else { return }
                try? await Task.sleep(for: .milliseconds(1200))
                debugRepo = true
            }
        #endif
    }

    // MARK: Header

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search all sources", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private func chips(_ proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs, id: \.self) { tab in
                    Button {
                        query = ""
                        Haptics.play(.selection)
                        withAnimation { proxy.scrollTo(tab, anchor: .top) }
                    } label: {
                        Label(tab.title, systemImage: tab.mode?.systemImage ?? "puzzlepiece.extension")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(tab.mode?.textTint ?? .primary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sources.jump.\(tab.rawValue)")
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private var updates: some View {
        let shown = model.updates.filter { !$0.tabs.isDisjoint(with: tabs) }
        if !shown.isEmpty {
            SourcesUpdatesStrip(updates: shown) { queue.enqueue(shown, app: app) }
                .padding(.horizontal, 16)
                .padding(.top, 14)
        }
    }

    @ViewBuilder
    private var queueStatus: some View {
        if !queue.failures.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(queue.failures, id: \.id) { failure in
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button("Dismiss") { queue.dismissFailures() }.font(.footnote.weight(.semibold))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sourcesCard()
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
        let active = queue.activeCount
        if active > 0 {
            HStack(spacing: 10) {
                ProgressView()
                Text("Installing \(active)…").font(.subheadline.weight(.semibold))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sourcesCard()
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }

    // MARK: Sections

    private func sourceItems(_ items: [SourceListItem], _ tab: ExtensionsTab) -> [SourceListItem] {
        items.filter { $0.isSource && $0.tabs.contains(tab) }
    }

    private func addons(_ items: [SourceListItem], _ tab: ExtensionsTab) -> [SourceListItem] {
        items.filter {
            switch $0.target {
            case .addon, .pluginRepo, .cloudStreamRepo: $0.tabs.contains(tab)
            default: false
            }
        }
    }

    private func servers(_ items: [SourceListItem], _ tab: ExtensionsTab) -> [SourceListItem] {
        items.filter {
            switch $0.target {
            case .jellyfin, .share: $0.tabs.contains(tab)
            case .suwayomi: tab == .manga
            case .bookServer: tab == .novels
            default: false
            }
        }
    }

    private func subtitle(_ tab: ExtensionsTab, items: [SourceListItem]) -> String {
        let sources = sourceItems(items, tab).count
        let extras = addons(items, tab).count
        switch tab {
        case .manga:
            return SourcesLogic.count(sources, "source") + " installed"
        case .novels:
            let catalogs = items.filter {
                if case .bookServer = $0.target {
                    true
                } else {
                    false
                }
            }.count
            return SourcesLogic.summary([(sources, "plugin"), (catalogs, "catalog")]) ?? "Nothing yet"
        default:
            return SourcesLogic.summary([(sources, "source"), (extras, "add-on")]) ?? "Nothing yet"
        }
    }

    private func explanation(_ tab: ExtensionsTab) -> String {
        switch tab {
        case .manga: "Repositories list sources you can install. A server runs sources for you."
        case .anime: "Aniyomi and Zangetsu style repositories, plus Stremio, Nuvio and SkyStream add-ons that "
            + "carry anime."
        case .moviesTV: "Films and series come from add-ons. Turning one off here turns it off in Anime too."
        default: "LNReader plugins for web and light novels; OPDS catalogs for your own books."
        }
    }

    private func addTitle(_ tab: ExtensionsTab) -> String {
        switch tab {
        case .manga: "Add a repository or server"
        case .anime: "Add a repository or add-on"
        case .moviesTV: "Add an add-on"
        default: "Add plugins or a catalog"
        }
    }

    private func section(_ tab: ExtensionsTab, items: [SourceListItem]) -> some View {
        let mode = tab.mode ?? .manga
        let repoList = SourcesLogic.repos(repos, items: candidates, tab: tab)
        let extras = addons(items, tab)
        let serverList = servers(items, tab)
        // Yorin servers without Mihon (no Suwayomi row above), such as CloudStream on this iPhone: their page holds
        // the CloudStream repositories and extensions, so it needs its own row.
        let yorinList = tab == .novels ? [] : app.yorinServer.servers.filter { $0.suwayomiServerID == nil }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(mode.tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode.title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text(subtitle(tab, items: items)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            Text(explanation(tab))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 10)
            // Builds without the extension runtime (the public ones, for now) don't offer a switch with nothing behind
            // it.
            if tab == .manga || tab == .anime, app.localExtensions.isInBuild {
                LocalExtensionsSection()
            }
            VStack(spacing: 0) {
                if !repoList.isEmpty {
                    groupLabel(tab == .novels ? "PLUGIN REPOSITORIES" : "EXTENSION REPOSITORIES")
                    ForEach(Array(repoList.enumerated()), id: \.element.url) { index, repo in
                        if index > 0 {
                            SourcesDivider()
                        }
                        repoRow(repo, tab: tab)
                    }
                }
                if !serverList.isEmpty || !yorinList.isEmpty {
                    groupLabel(tab == .novels ? "CATALOGS" : "SERVERS")
                    ForEach(Array(serverList.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            SourcesDivider()
                        }
                        serverRow(item)
                    }
                    ForEach(Array(yorinList.enumerated()), id: \.element.id) { index, record in
                        if index > 0 || !serverList.isEmpty {
                            SourcesDivider()
                        }
                        yorinServerRow(record)
                    }
                }
                if !extras.isEmpty {
                    addonBlock(extras, tab: tab)
                }
                if !repoList.isEmpty || !serverList.isEmpty || !yorinList.isEmpty || !extras.isEmpty {
                    Divider()
                }
                Button { addRequest = BrowseSourcesView.AddRequest(link: "") } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                        Text(addTitle(tab))
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sources.add.\(tab.rawValue)")
                if tab == .manga {
                    Divider()
                    Button { navigate(.yorinServerConnect) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "server.rack")
                            Text("Connect a Yorin server")
                            Spacer()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.readableAccent(on: palette.background))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sources.yorinServer.connect")
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private func groupLabel(_ title: String, trailing: (String, () -> Void)? = nil) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Button(trailing.0, action: trailing.1)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    // MARK: Rows

    private func repoRow(_ repo: SourcesLogic.Repo, tab: ExtensionsTab) -> some View {
        let key = SourcesPageModel.key(repo.url)
        let mine = candidates.filter { SourcesPageModel.key($0.repository) == key }
        let progress = SourcesLogic.progress(mine, tab: tab)
        return NavigationLink {
            RepositoryPage(url: repo.url, tab: tab)
        } label: {
            HStack(spacing: 12) {
                SourceIcon(name: repo.name, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(repo.name).font(.body.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(SourcesLogic.installedLine(progress))
                            .foregroundStyle(.secondary)
                        if progress.updates > 0 {
                            Text("· \(SourcesLogic.updatesLine(progress.updates))")
                                .fontWeight(.semibold)
                                .foregroundStyle(palette.readableAccent(on: palette.background))
                        }
                    }
                    .font(.caption)
                    ProgressBar(fraction: progress.fraction)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func serverRow(_ item: SourceListItem) -> some View {
        let route: Route? = switch item.target {
        case let .suwayomi(id): .suwayomiServer(id: id)
        case let .jellyfin(id): .mediaServer(sourceID: id)
        case let .share(id): .mediaShare(sourceID: id, path: "")
        case let .bookServer(id): .bookServer(sourceID: id)
        default: nil
        }
        return Button {
            if let route {
                navigate(route)
            }
        } label: {
            HStack(spacing: 12) {
                SourceMark(name: item.name, url: item.iconURL, tone: item.health.tone)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        SourceKindBadge(text: serverTag(item))
                        SourceMetaLine(detail: serverDetail(item), health: item.health)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .removeServerMenu(ServerRemovalTarget(item), request: $removingServer)
    }

    /// A Yorin server with no Suwayomi row: opens its page (repositories, extensions, engines).
    private func yorinServerRow(_ record: YorinServerRecord) -> some View {
        let extensions = record.cloudStreamExtensions.map { "\($0) CloudStream extension\($0 == 1 ? "" : "s")" }
        return Button {
            navigate(.yorinServer(id: record.serverID))
        } label: {
            HStack(spacing: 12) {
                SourceMark(name: record.name, showsDot: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name).font(.body.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        SourceKindBadge(text: "YORIN SERVER")
                        Text(extensions ?? "Repositories and extensions")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sources.yorinServer.\(record.serverID)")
    }

    private func serverTag(_ item: SourceListItem) -> String {
        switch item.target {
        case .suwayomi: "SUWAYOMI"
        case .jellyfin: "JELLYFIN"
        case .share: "FOLDER"
        default: "OPDS"
        }
    }

    private func serverDetail(_ item: SourceListItem) -> String {
        if case .suwayomi = item.target {
            // "Manga · Suwayomi · 240 sources" -> "240 sources".
            return item.detail.components(separatedBy: " · ").last ?? item.detail
        }
        return item.detail
    }

    @ViewBuilder
    private func addonBlock(_ extras: [SourceListItem], tab: ExtensionsTab) -> some View {
        let split = CloudStreamRepoLogic.grouped(
            extras.filter { !$0.isRepository }, group: \.group, isLead: { _ in false }
        )
        let repos = extras.filter(\.isRepository)
        if !split.plain.isEmpty || !split.groups.isEmpty {
            groupLabel(
                "ADD-ONS",
                trailing: app.media.stremio.addons.count > 1 ? ("Reorder", { reordering = true }) : nil
            )
            ForEach(Array(split.plain.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    SourcesDivider()
                }
                addonRow(item, tab: tab)
            }
            ForEach(split.groups, id: \.name) { group in
                Text(group.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        SourcesDivider()
                    }
                    addonRow(item, tab: tab)
                }
            }
        }
        if !repos.isEmpty {
            groupLabel("REPOSITORIES", trailing: nil)
            ForEach(Array(repos.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    SourcesDivider()
                }
                addonRow(item, tab: tab)
            }
        }
    }

    private func addonRow(_ item: SourceListItem, tab: ExtensionsTab) -> some View {
        let other: ExtensionsTab = tab == .anime ? .moviesTV : .anime
        let alsoIn = item.tabs.contains(other) && tabs.contains(other) ? "Also in \(other.title)" : item.detail
        return HStack(spacing: 12) {
            Button {
                switch item.target {
                case let .addon(key): navigate(.stremioAddon(key: key))
                case .pluginRepo: navigate(.mediaPlugins)
                case let .cloudStreamRepo(serverID, url): navigate(.cloudStreamRepo(serverID: serverID, url: url))
                default: navigate(.watchingSettings)
                }
            } label: {
                HStack(spacing: 12) {
                    SourceMark(name: item.name, url: item.iconURL, tone: item.health.tone, showsDot: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                        HStack(spacing: 6) {
                            SourceKindBadge(text: item.badge)
                            Text(addonLine(item, alsoIn: alsoIn))
                                .font(.caption)
                                .foregroundStyle(item.health.tone == .warn ? Color.orange : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            addonSwitch(item)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contextMenu {
            if case .pluginRepo = item.target {
                Button("Remove repository", systemImage: "trash", role: .destructive) {
                    Task { await model.remove(item, app: app, preferences: preferences) }
                }
            }
            if case let .cloudStreamRepo(serverID, url) = item.target {
                Button("Remove repository", systemImage: "trash", role: .destructive) {
                    removingRepo = CloudStreamRepoTarget(serverID: serverID, url: url, name: item.name)
                }
            }
        }
    }

    private func addonLine(_ item: SourceListItem, alsoIn: String) -> String {
        if case let .addon(key) = item.target,
           let addon = app.media.stremio.addons.first(where: { $0.key == key }) {
            if addon.ref.needsSetup {
                return "Needs setting up again"
            }
            if !addon.ref.enabled {
                return "Off"
            }
        }
        return alsoIn
    }

    @ViewBuilder
    private func addonSwitch(_ item: SourceListItem) -> some View {
        if case let .addon(key) = item.target,
           let addon = app.media.stremio.addons.first(where: { $0.key == key }), !addon.ref.needsSetup,
           app.yorinServer.owner(ofAddon: key) == nil {
            Toggle("Enabled", isOn: Binding {
                addon.ref.enabled
            } set: { on in
                Task { await app.media.stremio.setEnabled(addon, on) }
            })
            .labelsHidden()
            .tint(palette.primary)
            .accessibilityLabel("\(item.name) on")
        } else {
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
    }

    // MARK: For every type

    private var forEveryType: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("For every type").font(.title3.weight(.bold)).padding(.horizontal, 20).padding(.top, 26)
                .padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                Button { choosingLanguages = true } label: {
                    commonRow(
                        "Languages", subtitle: languageSummary, symbol: "globe", color: .blue
                    )
                }
                .buttonStyle(.plain)
                SourcesDivider()
                NavigationLink(value: Route.sourceHealth) {
                    commonRow(
                        "Source health", subtitle: healthSummary, symbol: "stethoscope", color: .red
                    )
                }
                .buttonStyle(.plain)
                SourcesDivider()
                NavigationLink {
                    MigrationSourcesView()
                } label: {
                    commonRow(
                        "Migrate titles", subtitle: "Move titles to another source",
                        symbol: "arrow.left.arrow.right", color: .purple
                    )
                }
                .buttonStyle(.plain)
                accountRow
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private var languageSummary: String {
        let names = SourceSections.sortedLanguages(preferences.enabledLanguages).map(SourceSections.languageName)
        return names.isEmpty ? "All languages" : names.joined(separator: ", ")
    }

    private var healthSummary: String {
        let problems = app.health.problemCount
        return problems == 0 ? "All sources answering"
            : "\(SourcesLogic.count(problems, "source")) not answering"
    }

    /// The Yorin account row, where this build has the account (the checks the first-run card uses).
    @ViewBuilder
    private var accountRow: some View {
        if let accountSetup, accountSetup.summary() != nil {
            SourcesDivider()
            Button { accountSetup.open() } label: {
                commonRow(
                    "Yorin account", subtitle: "Your sources on every device",
                    symbol: "person.crop.circle", color: .orange
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sources-account-row")
        } else if app.account.isAvailable {
            SourcesDivider()
            NavigationLink(value: Route.accountSettings) {
                commonRow(
                    "Yorin account",
                    subtitle: app.account.isSignedIn ? "Your sources on every device" : "Sign in to copy your sources",
                    symbol: "person.crop.circle", color: .orange
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func commonRow(_ title: String, subtitle: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    // MARK: Search

    /// Search across every source of the types that are on: what is installed, then what the repositories offer.
    @ViewBuilder
    private func results(_ items: [SourceListItem]) -> some View {
        let installed = items.filter {
            ($0.isSource || addonTarget($0)) && !$0.tabs.isDisjoint(with: tabs) && matches($0.name)
        }
        let installedIDs = Set(installed.map(\.id))
        let offered = model.available.filter { item in
            let candidate = item.candidate
            return !item.installed && !installedIDs.contains(item.id) && candidate.runnable && candidate.installable
                && !item.tabs.isDisjoint(with: tabs) && matches(item.name)
                && SourcesLogic.isInLanguages(item.lang, preferences.enabledLanguages)
        }
        .prefix(60)
        if installed.isEmpty, offered.isEmpty {
            Text("Nothing matches “\(query)”.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(20)
        }
        if !installed.isEmpty {
            SourcesSectionLabel("INSTALLED · \(installed.count)")
            LazyVStack(spacing: 0) {
                ForEach(Array(installed.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        SourcesDivider()
                    }
                    Button { open(item) } label: {
                        HStack(spacing: 12) {
                            SourceMark(name: item.name, url: item.iconURL, tone: item.health.tone)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                                    SourceKindBadge(text: item.badge)
                                }
                                SourceMetaLine(detail: item.detail, health: item.health)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(minHeight: 60)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
        if !offered.isEmpty {
            SourcesSectionLabel("NOT INSTALLED · \(offered.count)")
            LazyVStack(spacing: 0) {
                ForEach(Array(offered.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        SourcesDivider()
                    }
                    HStack(spacing: 12) {
                        SourceIcon(name: item.name, url: item.iconURL, size: 40).opacity(0.9)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                                SourceKindBadge(text: item.badge)
                            }
                            Text(item.detail + " · from "
                                + (URL(string: item.repository).map(AppModel.repositoryLabel) ?? item.repository)
                                + (item.unverified ? " · Unverified repo" : ""))
                                .font(.caption)
                                .foregroundStyle(item.unverified ? Color.orange : Color.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        SourceGetControl(state: queue.state(item.id), title: "Install") {
                            if item.unverified {
                                pendingUnverified = item
                            } else {
                                queue.enqueue([item], app: app)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 60)
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private func addonTarget(_ item: SourceListItem) -> Bool {
        switch item.target {
        case .addon, .pluginRepo, .cloudStreamRepo: true
        default: false
        }
    }

    private func open(_ item: SourceListItem) {
        switch item.target {
        case .manga, .local, .media, .novel: detail = item
        case let .addon(key): navigate(.stremioAddon(key: key))
        case .pluginRepo: navigate(.mediaPlugins)
        case let .cloudStreamRepo(serverID, url): navigate(.cloudStreamRepo(serverID: serverID, url: url))
        case let .jellyfin(id): navigate(.mediaServer(sourceID: id))
        case let .share(id): navigate(.mediaShare(sourceID: id, path: ""))
        case let .suwayomi(id): navigate(.suwayomiServer(id: id))
        case let .bookServer(id): navigate(.bookServer(sourceID: id))
        }
    }
}

/// The thin bar under a repository's counts.
private struct ProgressBar: View {
    let fraction: Double

    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(palette.primary).frame(width: max(proxy.size.width * fraction, fraction > 0 ? 4 : 0))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Drag the add-ons into the order streams are listed in.
private struct AddonOrderSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let hub = app.media.stremio
            List {
                Section {
                    ForEach(hub.addons) { addon in
                        HStack(spacing: 12) {
                            StremioAddonLogo(url: app.yorinServer.iconURL(forAddon: addon.key) ?? addon.manifest.logo)
                            Text(addon.name)
                        }
                    }
                    .onMove { source, destination in
                        var ordered = hub.addons
                        ordered.move(fromOffsets: source, toOffset: destination)
                        Task { await hub.reorder(ordered) }
                    }
                } footer: {
                    Text("Streams are listed in this order. Drag to change it.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .themedBackground()
            .navigationTitle("Add-on order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
