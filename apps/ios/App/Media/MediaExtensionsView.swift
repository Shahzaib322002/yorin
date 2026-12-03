import MangaData
import MediaRuntime
import SwiftUI

/// Extensions & Add-ons: a Sources | Add-ons segment. Sources has the manga Extensions page's structure (updates,
/// installed, available by language) with type chips; Add-ons lists the installed Stremio add-ons.
struct MediaExtensionsView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case sources = "Sources"
        case addons = "Add-ons"

        var id: String {
            rawValue
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var segment: Segment
    @State private var model = MediaExtensionsModel()
    @State private var query = ""
    @State private var pendingUnverified: MediaRepoEntry?
    @State private var addingAddon = false

    init(initialSegment: Segment = .sources) {
        _segment = State(initialValue: initialSegment)
    }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $segment) {
                    ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if segment == .addons {
                StremioAddonsSections(adding: $addingAddon)
            } else {
                sourcesContent
            }
        }
        .themedBackground()
        .sheet(isPresented: $addingAddon) {
            StremioAddAddonSheet()
        }
        .navigationTitle("Extensions & Add-ons")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search sources")
        .refreshable { await model.refresh(hub: app.media, reload: true) }
        .task { await model.refresh(hub: app.media, reload: false) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    MediaRepositoriesView { Task { await model.refresh(hub: app.media, reload: true) } }
                } label: {
                    Image(systemName: "list.bullet.rectangle")
                }
                .accessibilityLabel("Repositories")
            }
        }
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
                        Button("Remove", role: .destructive) { remove(repo) }
                    }
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) { remove(repo) }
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
                } catch {
                    message = error.localizedDescription
                    Haptics.play(.failure)
                }
            }
        }
    }

    private func remove(_ repo: MediaSourceRepoRecordSummary) {
        guard let url = URL(string: repo.url) else { return }
        Task {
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
