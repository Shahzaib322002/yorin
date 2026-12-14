import AixRuntime
import ExtensionRuntime
import SwiftUI

/// The sources page, after Aidoku's: updates, installed, then what the source lists and
/// extension repositories offer, by language. JavaScript extensions and Aidoku sources share it.
struct ExtensionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var model = SourcesModel()
    @State private var lists = AidokuSourceLists.shared
    @State private var query: String
    @State private var addingSuwayomi = false
    /// In a sheet it has Done; pushed on the Browse tab, Back.
    private let showsDone: Bool
    /// Inside the Extensions page's Manga tab: that page has the title.
    private let embedded: Bool

    init(showsDone: Bool = true, embedded: Bool = false, initialQuery: String = "") {
        self.showsDone = showsDone
        self.embedded = embedded
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        List {
            if query.isEmpty {
                SuwayomiSourcesSections { addingSuwayomi = true }
            }
            errorSection
            updatesSection
            installedSection
            availableSections
        }
        .themedBackground()
        .overlay {
            if model.loading, model.available.isEmpty, model.installed.isEmpty {
                ProgressView()
            } else if !model.loading, model.available.isEmpty, model.installed.isEmpty, app.suwayomi.servers.isEmpty {
                ContentUnavailableView {
                    Label("No sources", systemImage: "shippingbox")
                } description: {
                    Text("No extension repositories yet. Add one by pasting its URL.")
                } actions: {
                    NavigationLink("Add a repository") { ExtensionSettingsView() }
                        .buttonStyle(.borderedProminent)
                    FindRepositoriesButton()
                }
            }
        }
        .searchable(text: $query, prompt: "Search sources")
        .refreshable {
            Haptics.play(.press)
            await refresh(reload: true)
        }
        .modifier(SourcesTitle(embedded: embedded))
        .toolbar { toolbar }
        .sheet(isPresented: $addingSuwayomi) {
            MediaServerAddSheet(prefill: .init(kind: .suwayomi))
        }
        .task { await refresh(reload: false) }
        .onChange(of: lists.urls) { Task { await refresh(reload: false) } }
        .onChange(of: preferences.extensionRepositories) { Task { await refresh(reload: false) } }
    }

    private func refresh(reload: Bool) async {
        await model.refresh(
            app: app,
            repositories: preferences.extensionRepositories,
            lists: lists.urls,
            reload: reload
        )
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if showsDone {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task { await refresh(reload: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel("Check for updates")
            .disabled(model.loading)
        }
        ToolbarItem(placement: .topBarLeading) {
            NavigationLink {
                ExtensionSettingsView()
            } label: {
                Image(systemName: "list.bullet.rectangle")
            }
            .accessibilityLabel("Source lists")
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink(value: Route.manageSources(.manga)) {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("Manage sources")
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var errorSection: some View {
        if !model.errors.isEmpty {
            Section {
                ForEach(model.errors, id: \.self) { error in
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button("Dismiss") { model.errors = [] }.font(.footnote)
            }
            .themedRows()
        }
    }

    @ViewBuilder
    private var updatesSection: some View {
        let updates = model.updates.filter(matches)
        if !updates.isEmpty {
            Section {
                ForEach(updates) { entry in
                    row(entry, action: .update)
                }
            } header: {
                HStack {
                    CountedHeader(title: "Updates", count: updates.count)
                    Spacer()
                    Button("Update all") { Task { await model.installAll(model.updates, app: app) } }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                }
            }
            .themedRows()
        }
    }

    @ViewBuilder
    private var installedSection: some View {
        ForEach([SourceRuntimeKind.javaScript, .aidoku], id: \.self) { runtime in
            installedSection(runtime)
        }
        let installed = model.installed.filter { matches($0.name) }
        if !installed.isEmpty || !model.broken.isEmpty {
            Section {} footer: {
                Text("\(installed.count) installed · \(totalAvailable) more available")
            }
        }
    }

    @ViewBuilder
    private func installedSection(_ runtime: SourceRuntimeKind) -> some View {
        let installed = model.installed.filter { $0.runtime == runtime && matches($0.name) }
        let broken = model.broken.filter { $0.runtime == runtime }
        if !installed.isEmpty || !broken.isEmpty {
            Section {
                ForEach(installed) { entry in
                    SourcePackageRow(
                        name: entry.name,
                        iconURL: entry.iconURL,
                        detail: "\(SourceSections.languageName(entry.lang)) · \(entry.versionName)",
                        runtime: entry.runtime,
                        isNSFW: entry.isNSFW,
                        action: .uninstall,
                        state: state(entry.id)
                    ) { Task { await model.uninstall(id: entry.id, app: app) } }
                }
                ForEach(broken) { entry in
                    SourcePackageRow(
                        name: entry.name,
                        iconURL: nil,
                        detail: entry.reason,
                        runtime: entry.runtime,
                        action: .uninstall,
                        state: state(entry.id)
                    ) { Task { await model.uninstall(id: entry.id, app: app) } }
                }
            } header: {
                CountedHeader(
                    title: "Installed · \(SourceSections.groupName(runtime))",
                    count: installed.count + broken.count
                )
            }
            .themedRows()
        }
    }

    /// Sources offered by the lists and repositories that aren't installed, in enabled languages.
    private var totalAvailable: Int {
        model.notInstalled(languages: preferences.enabledLanguages).count
    }

    private var availableSections: some View {
        let available = model.notInstalled(languages: preferences.enabledLanguages).filter(matches)
        // Our sources first, then Aidoku's, each grouped by language.
        let groups = [SourceRuntimeKind.javaScript, .aidoku].flatMap { runtime in
            let byLanguage = Dictionary(grouping: available.filter { $0.runtime == runtime }, by: \.lang)
            return SourceSections.sortedLanguages(byLanguage.keys).map { lang in
                AvailableGroup(runtime: runtime, lang: lang, entries: byLanguage[lang] ?? [])
            }
        }
        return ForEach(groups) { group in
            Section {
                ForEach(group.entries) { entry in
                    row(entry, action: .install)
                }
            } header: {
                CountedHeader(
                    title: SourceSections.title(language: group.lang, runtime: group.runtime),
                    count: group.entries.count
                )
            }
            .themedRows()
        }
    }

    private func row(_ entry: SourceEntry, action: SourcePackageRow.Action) -> some View {
        SourcePackageRow(
            name: entry.name,
            iconURL: entry.iconURL,
            detail: "\(SourceSections.languageName(entry.lang)) · \(entry.versionName)",
            runtime: entry.runtime,
            isNSFW: entry.isNSFW,
            containsNSFW: entry.containsNSFW,
            action: action,
            state: state(entry.id)
        ) { Task { await model.install(entry, app: app) } }
    }

    private func state(_ id: String) -> SourcePackageRow.Progress {
        guard model.working.contains(id) else { return .idle }
        return model.progress[id].map { .downloading($0) } ?? .working
    }

    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private func matches(_ entry: SourceEntry) -> Bool {
        matches(entry.name)
    }
}

/// A source package with its install, update or remove button, as Aidoku's source rows.
/// Not-installed sources of one runtime and language.
private struct AvailableGroup: Identifiable {
    let runtime: SourceRuntimeKind
    let lang: String
    let entries: [SourceEntry]
    var id: String {
        "\(runtime.rawValue)-\(lang)"
    }
}

/// The "Find repositories" link in empty states and under the repository lists: it opens the
/// community page in the browser and nothing else.
struct FindRepositoriesButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Find repositories") { openURL(Brand.repositoryHub) }
            .buttonStyle(.borderless)
            .font(.subheadline)
    }
}

struct SourcePackageRow: View {
    enum Action {
        case install, update, uninstall

        var title: String {
            switch self {
            case .install: "Get"
            case .update: "Update"
            case .uninstall: "Remove"
            }
        }
    }

    enum Progress: Equatable {
        case idle, working
        case downloading(Double)
    }

    let name: String
    let iconURL: URL?
    let detail: String
    let runtime: SourceRuntimeKind
    var isNSFW = false
    var containsNSFW = false
    let action: Action
    let state: Progress
    let perform: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            SourceIcon(name: name, url: iconURL, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                SourceTitle(name: name, runtime: runtime.rawValue, isNSFW: isNSFW, containsNSFW: containsNSFW)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            if action == .uninstall, state == .idle {
                Button("Remove", systemImage: "trash", role: .destructive, action: perform)
            }
        }
    }

    @ViewBuilder
    private var control: some View {
        switch state {
        case .idle:
            Button(action.title, action: perform)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .foregroundStyle(action == .uninstall ? Color.red : palette.onPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(
                    action == .uninstall ? Color.red.opacity(0.14) : palette.primary,
                    in: Capsule()
                )
        case .working:
            ProgressView().frame(width: 28, height: 28)
        case let .downloading(fraction):
            ZStack {
                Circle().stroke(palette.primary.opacity(0.2), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(fraction, 0.03))
                    .stroke(palette.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.15), value: fraction)
            }
            .frame(width: 24, height: 24)
            .padding(2)
            .accessibilityLabel("Downloading, \(Int(fraction * 100)) percent")
        }
    }
}

/// "Sources" as the page's title, unless the Extensions page already has its own.
private struct SourcesTitle: ViewModifier {
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content.navigationTitle("Sources").navigationBarTitleDisplayMode(.inline)
        }
    }
}
