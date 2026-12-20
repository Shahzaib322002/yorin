import MangaCore
import SwiftUI

/// One repository: its logo, link and kinds, Install all in your languages and Update, a kind filter, what is
/// installed and what is not, and Remove repository. Opened from Get more, Browse › Sources and Settings › Sources.
struct RepositoryPage: View {
    let url: String

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var filter: ExtensionsTab?
    @State private var confirmingRemoval = false
    @State private var choosingLanguages = false
    @State private var detail: SourceListItem?
    @State private var pendingUnverified: [AvailableItem] = []
    @State private var narrow = RepositoryFilter()
    private let model = SourcesPageModel.shared
    private var queue = SourceInstallQueue.shared

    /// `tab` is the kind the page opens filtered to (the mode Browse was in, or the Settings section).
    init(url: String, tab: ExtensionsTab? = nil) {
        self.url = url
        _filter = State(initialValue: tab)
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            func value(_ flag: String) -> String? {
                arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            }
            var preset = RepositoryFilter()
            preset.query = value("-repo-query") ?? ""
            preset.status = RepositoryFilter.Status.allCases.first {
                $0.rawValue.replacingOccurrences(of: " ", with: "").lowercased() == value("-repo-status")?.lowercased()
            } ?? .all
            preset.showsAdult = arguments.contains("-repo-adult")
            _narrow = State(initialValue: preset)
        #endif
    }

    private var repo: SourceRepoItem? {
        model.repos.first { SourcesPageModel.key($0.url) == SourcesPageModel.key(url) }
    }

    private var items: [AvailableItem] {
        model.available.filter { SourcesPageModel.key($0.repository) == SourcesPageModel.key(url) }
    }

    private var name: String {
        repo?.name ?? AppModel.repositoryLabel(URL(string: url) ?? URL(fileURLWithPath: "/"))
    }

    private var link: String {
        url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    var body: some View {
        let items = items
        let candidates = items.map(\.candidate)
        let kinds = SourcesLogic.kinds(candidates)
        // A kind the repository does not have falls back to All.
        let active = filter.flatMap { wanted in kinds.contains { $0.tab == wanted } ? wanted : nil }
        let yours = preferences.enabledLanguages
        let base = SourcesLogic.lists(candidates, tab: active, languages: narrow.languagesForLists(yours))
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Everything the chips and the search leave out is cut once here, not per row.
        let lists = narrow.apply(base, items: byID)
        let installedByID = Dictionary(
            model.installedItems(app: app).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let ofKind = items.filter { active == nil || $0.tabs.contains(active ?? .all) }
        ScrollView {
            VStack(spacing: 0) {
                header(kinds: kinds)
                refreshBanner
                actions(
                    lists: narrow.language == .yours ? base : SourcesLogic.lists(
                        candidates,
                        tab: active,
                        languages: yours
                    ),
                    byID: byID
                )
                if kinds.count > 1 {
                    kindFilter(kinds: kinds, total: candidates.count, active: active)
                }
                if !items.isEmpty {
                    chips(ofKind: ofKind, yours: yours)
                }
                installedCard(lists.installed, byID: byID, installed: installedByID)
                notInstalledCard(lists.notInstalled, byID: byID)
                if lists.installed.isEmpty, lists.notInstalled.isEmpty, !items.isEmpty {
                    emptyResult(hiddenByLanguage: narrow.language == .yours && !ofKind.isEmpty)
                }
                Button { choosingLanguages = true } label: {
                    Text(
                        narrow.language == .yours
                            ? "Only your languages are shown. Change them in Settings › Sources › Languages."
                            : "Your languages are set in Settings › Sources › Languages."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                removeSection
            }
            .padding(.bottom, 32)
        }
        .themedBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $narrow.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search extensions"
        )
        .autocorrectionDisabled()
        #if DEBUG
            .task {
                // `-repo-install <package>`: installs it on open, to review an inline install error.
                let arguments = ProcessInfo.processInfo.arguments
                guard let index = arguments.firstIndex(of: "-repo-install"), index + 1 < arguments.count else { return }
                try? await Task.sleep(for: .seconds(2))
                queue.enqueue(
                    items.filter { $0.id == "local:\(arguments[index + 1])" || $0.name == arguments[index + 1] },
                    app: app
                )
            }
        #endif
            .task { await model.reloadInstalled(app: app, preferences: preferences) }
            .onChange(of: queue.finished) { Task { await model.reloadInstalled(app: app, preferences: preferences) } }
            .sheet(isPresented: $choosingLanguages) { SourcesLanguagesSheet(available: model.available) }
            .sheet(item: $detail) { item in
                SourceSheet(
                    item: item,
                    update: model.updates.first { $0.id == item.id },
                    libraryTitles: item.sourceIDs.reduce(0) { $0 + (model.libraryCounts[$1] ?? 0) }
                ) {
                    Task { await model.remove(item, app: app, preferences: preferences) }
                }
            }
            .confirmationDialog("Remove \(name)?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Remove repository", role: .destructive) {
                    guard let repo else { return }
                    Task {
                        await model.removeRepository(repo, withSources: false, app: app, preferences: preferences)
                        dismiss()
                    }
                }
            } message: {
                Text("Installed sources stay, but stop getting updates.")
            }
            .alert(
                "Install unverified sources?",
                isPresented: Binding { !pendingUnverified.isEmpty } set: {
                    if !$0 {
                        pendingUnverified = []
                    }
                }
            ) {
                Button("Install") {
                    queue.enqueue(pendingUnverified, app: app)
                    pendingUnverified = []
                }
                Button("Cancel", role: .cancel) { pendingUnverified = [] }
            } message: {
                Text("This repository isn't checked by \(Brand.name). Its scripts run in their own sandbox, but only "
                    + "install sources you trust.")
            }
    }

    // MARK: Header

    private func header(kinds: [(tab: ExtensionsTab, count: Int)]) -> some View {
        VStack(spacing: 6) {
            SourceIcon(name: name, size: 64)
            Text(name).font(.title2.weight(.heavy)).multilineTextAlignment(.center)
            Text(link).font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 6) {
                ForEach(kinds, id: \.tab) { kind in
                    Text("\(kind.tab.title.uppercased()) \(kind.count)")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(kind.tab.mode?.textTint ?? palette.primary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((kind.tab.mode?.tint ?? palette.primary).opacity(0.16), in: Capsule())
                }
            }
            if repo?.signed == false {
                Label("Unverified repository", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private func actions(lists: SourcesLogic.Lists, byID: [String: AvailableItem]) -> some View {
        HStack(spacing: 10) {
            let missing = lists.notInstalled.compactMap { byID[$0] }
            Button(SourcesLogic.installAllTitle(count: missing.count, languages: preferences.enabledLanguages)) {
                installAll(missing)
            }
            .buttonStyle(SourcesPrimaryButtonStyle())
            .disabled(missing.isEmpty)
            .accessibilityIdentifier("repo.installAll")
            if !lists.updates.isEmpty {
                Button("Update \(lists.updates.count)") {
                    queue.enqueue(lists.updates.compactMap { byID[$0] }, app: app)
                }
                .buttonStyle(SourcesSecondaryButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("repo.updateAll")
            }
        }
        .padding(.horizontal, 16)
    }

    private func kindFilter(
        kinds: [(tab: ExtensionsTab, count: Int)],
        total: Int,
        active: ExtensionsTab?
    ) -> some View {
        Picker("Kind", selection: Binding { active } set: { filter = $0 }) {
            Text("All \(total)").tag(ExtensionsTab?.none)
            ForEach(kinds, id: \.tab) { kind in
                Text("\(kind.tab.title) \(kind.count)").tag(ExtensionsTab?.some(kind.tab))
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    // MARK: Lists

    @ViewBuilder
    private func installedCard(
        _ ids: [String],
        byID: [String: AvailableItem],
        installed: [String: SourceListItem]
    ) -> some View {
        if !ids.isEmpty {
            SourcesSectionLabel("INSTALLED · \(ids.count)")
            LazyVStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    if let item = byID[id] {
                        if index > 0 {
                            SourcesDivider()
                        }
                        installedRow(item, current: installed[id])
                    }
                }
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        }
    }

    private func installedRow(_ item: AvailableItem, current: SourceListItem?) -> some View {
        HStack(spacing: 12) {
            SourceIcon(name: item.name, url: item.iconURL, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                Text(versionLine(item, current: current)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                installError(item)
            }
            Spacer(minLength: 8)
            if item.hasUpdate {
                SourceGetControl(state: queue.state(item.id), title: "Update") {
                    queue.enqueue([item], app: app)
                }
            } else {
                Label("Installed", systemImage: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .onTapGesture { detail = current }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// "English", or "English · v1.4.2 → v1.4.3" when the repository has a newer version.
    private func versionLine(_ item: AvailableItem, current: SourceListItem?) -> String {
        let language = SourceSections.languageName(item.lang)
        guard item.hasUpdate, let old = current?.version,
              let new = item.detail.components(separatedBy: " · ").last, new != language else { return language }
        return "\(language) · \(old) → \(new)"
    }

    @ViewBuilder
    private func notInstalledCard(_ ids: [String], byID: [String: AvailableItem]) -> some View {
        if !ids.isEmpty {
            SourcesSectionLabel("NOT INSTALLED · \(ids.count)")
            LazyVStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    if let item = byID[id] {
                        if index > 0 {
                            SourcesDivider()
                        }
                        HStack(spacing: 12) {
                            SourceIcon(name: item.name, url: item.iconURL, size: 40).opacity(0.9)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                                Text(SourceSections.languageName(item.lang) + (item.nsfw ? " · 18+" : "")
                                    + (item.unverified ? " · Unverified" : ""))
                                    .font(.caption)
                                    .foregroundStyle(item.unverified ? Color.orange : Color.secondary)
                                    .lineLimit(1)
                                installError(item)
                            }
                            Spacer(minLength: 8)
                            SourceGetControl(state: queue.state(item.id), title: "Install") {
                                if item.unverified {
                                    pendingUnverified = [item]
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
            }
            .sourcesCard()
            .padding(.horizontal, 16)
        } else if items.isEmpty, model.loadedOnce {
            Text("This repository lists no sources yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(20)
        }
    }
}

extension RepositoryPage {
    /// Why an install failed, on its own row: the queue's "<name>: <reason>" without the name.
    @ViewBuilder
    private func installError(_ item: AvailableItem) -> some View {
        if case let .failed(message) = queue.state(item.id) {
            let reason = message.hasPrefix("\(item.name): ") ? String(message.dropFirst(item.name.count + 2)) : message
            Text(reason)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Install failed: \(reason)")
        }
    }

    /// The repository's own fetch errors, inline at the top instead of an alert.
    @ViewBuilder
    private var refreshBanner: some View {
        let label = AppModel.repositoryLabel(URL(string: url) ?? URL(fileURLWithPath: "/"))
        let mine = model.failures.filter { $0.hasPrefix("\(label):") }
        if !mine.isEmpty {
            Label {
                Text(mine.joined(separator: "\n")).font(.footnote).lineLimit(3)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Chips

    private func chips(ofKind: [AvailableItem], yours: Set<String>) -> some View {
        var counts: [String: Int] = [:]
        for item in ofKind {
            counts[SourcesLogic.languageKey(item.lang), default: 0] += 1
        }
        let codes = SourceSections.sortedLanguages(counts.keys)
        let languageTitle: String = switch narrow.language {
        case .yours: "Your languages"
        case .all: "All languages"
        case let .only(code): SourceSections.languageName(code)
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Status", selection: $narrow.status) {
                        ForEach(RepositoryFilter.Status.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    FilterChip(title: narrow.status.rawValue, menu: true, active: narrow.status != .all)
                }
                .accessibilityLabel("Status: \(narrow.status.rawValue)")
                Menu {
                    Picker("Language", selection: $narrow.language) {
                        Text("Your languages").tag(RepositoryFilter.Language.yours)
                        Text("All languages (\(ofKind.count))").tag(RepositoryFilter.Language.all)
                        ForEach(codes, id: \.self) { code in
                            Text("\(SourceSections.languageName(code)) (\(counts[code] ?? 0))")
                                .tag(RepositoryFilter.Language.only(code))
                        }
                    }
                    Divider()
                    Button("Choose your languages…", systemImage: "globe") { choosingLanguages = true }
                } label: {
                    FilterChip(title: languageTitle, menu: true, active: narrow.language != .yours)
                }
                .accessibilityLabel("Language: \(languageTitle)")
                Button { narrow.showsAdult.toggle() } label: {
                    FilterChip(
                        title: "18+",
                        systemImage: narrow.showsAdult ? "eye" : "eye.slash",
                        active: narrow.showsAdult
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(narrow.showsAdult ? "18+ shown" : "18+ hidden")
                .accessibilityAddTraits(.isToggle)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 6)
    }

    private func emptyResult(hiddenByLanguage: Bool) -> some View {
        VStack(spacing: 8) {
            if hiddenByLanguage, narrow.query.isEmpty, narrow.status == .all {
                Text("Nothing in your languages here.").font(.subheadline).foregroundStyle(.secondary)
                Button("Show all languages") { narrow.language = .all }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            } else {
                Text("No extensions match").font(.subheadline).foregroundStyle(.secondary)
                Button("Clear filters") { narrow = RepositoryFilter() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
        .accessibilityElement(children: .contain)
    }

    private func installAll(_ missing: [AvailableItem]) {
        if missing.contains(where: \.unverified) {
            pendingUnverified = missing
        } else {
            queue.enqueue(missing, app: app)
        }
    }

    private var removeSection: some View {
        VStack(spacing: 8) {
            Button("Remove repository", role: .destructive) { confirmingRemoval = true }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .sourcesCard()
                .padding(.horizontal, 16)
                .accessibilityIdentifier("repo.remove")
            Text("Installed sources stay, but stop getting updates.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 24)
    }
}

/// Which languages count as yours: Get more, each repository and Browse show these.
struct SourcesLanguagesSheet: View {
    let available: [AvailableItem]

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    private var codes: [String] {
        let offered = Set(available.map { $0.lang.lowercased() == "multi" ? "all" : $0.lang })
        return SourceSections
            .sortedLanguages(Set(ExtensionSettingsView.commonLanguages).union(preferences.enabledLanguages)
                .union(offered))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(codes, id: \.self) { code in
                        Toggle(SourceSections.languageName(code), isOn: Binding {
                            preferences.enabledLanguages.contains(code)
                        } set: { on in
                            if on {
                                preferences.enabledLanguages.insert(code)
                            } else {
                                preferences.enabledLanguages.remove(code)
                            }
                        })
                        .tint(palette.primary)
                    }
                } footer: {
                    Text("Get more, each repository and Browse list sources in your languages.")
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle("Languages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
