import MangaCore
import MediaCore
import SwiftUI

/// Extensions & Add-ons › Plugins: Nuvio-format plugin repositories (`docs/NUVIO_PLUGINS.md`) and SkyStream ones
/// (`docs/CLOUDSTREAM_SKYSTREAM.md`). Add a repository by its link; each provider has a switch; Update downloads the manifest and scripts again; Remove drops it. The user's
/// TMDB key (optional) lets plugins find titles that have no TMDB id.
struct NuvioPluginsView: View {
    @Environment(AppModel.self) private var app
    @State private var adding = false
    @State private var busy: String?
    @State private var error: String?
    @State private var removing: NuvioRepoState?
    @State private var editingKey = false

    var body: some View {
        let plugins = app.media.plugins
        List {
            Section {
                Button {
                    adding = true
                } label: {
                    Label("Add repository", systemImage: "plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(NuvioPluginsView.note)
            }
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .themedRows()
            }
            ForEach(plugins.repos) { repo in
                repoSection(repo)
            }
            if plugins.repos.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No plugins",
                        systemImage: "puzzlepiece",
                        description: Text(
                            "Plugins find streams for movies and TV episodes. Add a repository by its link."
                        )
                    )
                    .listRowBackground(Color.clear)
                }
            }
            Section {
                Button {
                    editingKey = true
                } label: {
                    HStack {
                        Text("TMDB API key").foregroundStyle(.primary)
                        Spacer()
                        Text(plugins.tmdbKey == nil ? "Not set" : "Saved").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(
                    "Optional. Your own TMDB API key (v3) is passed to plugins and lets \(Brand.name) find titles "
                        + "that have no TMDB id. This product uses the TMDB API but is not endorsed or certified "
                        + "by TMDB."
                )
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Plugins")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) {
            NuvioAddRepositorySheet()
        }
        .alert("TMDB API key", isPresented: $editingKey) {
            NuvioKeyField()
        } message: {
            Text("Paste your TMDB API key (v3). Leave it empty to remove it.")
        }
        .confirmationDialog(
            "Remove this repository?",
            isPresented: Binding { removing != nil } set: {
                if !$0 {
                    removing = nil
                }
            },
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let removing {
                    plugins.remove(removing.url)
                }
                removing = nil
            }
        } message: {
            Text("Its plugins and their scripts are deleted.")
        }
    }

    /// "SkyStream · v1.0 · host" under a repository.
    static func facts(_ manifest: NuvioManifest?, url: String) -> String {
        [
            manifest?.isSkyStream == true ? "SkyStream" : nil,
            manifest?.version.map { "v\($0)" },
            URL(string: url)?.host(),
        ].compactMap(\.self).joined(separator: " · ")
    }

    static let note = "Plugins are code you choose to install from a repository. \(Brand.name) doesn't check them; "
        + "they run in a sandbox with network access only. Only add repositories you trust."

    @ViewBuilder
    private func repoSection(_ repo: NuvioRepoState) -> some View {
        let plugins = app.media.plugins
        let manifest = plugins.manifest(repo)
        Section {
            ForEach(manifest?.providers ?? []) { entry in
                NuvioProviderRow(repo: repo, entry: entry)
            }
            HStack {
                Button {
                    busy = repo.url
                    error = nil
                    Task {
                        do {
                            try await plugins.update(repo.url)
                        } catch {
                            self.error = error.localizedDescription
                        }
                        busy = nil
                    }
                } label: {
                    if busy == repo.url {
                        ProgressView()
                    } else {
                        Label("Update", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(busy != nil)
                Spacer()
                Button("Remove", role: .destructive) {
                    removing = repo
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(manifest?.name ?? repo.url)
        } footer: {
            Text(NuvioPluginsView.facts(manifest, url: repo.url))
        }
        .themedRows()
    }
}

/// A provider: name, what it serves and its state, the switch (off and disabled where it can't run).
private struct NuvioProviderRow: View {
    let repo: NuvioRepoState
    let entry: NuvioProviderEntry

    @Environment(AppModel.self) private var app

    var body: some View {
        let plugins = app.media.plugins
        let state = plugins.state(repo, entry.id)
        HStack(spacing: 12) {
            StremioAddonLogo(url: entry.logo)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(1)
                Text(subtitle(state))
                    .font(.caption)
                    .foregroundStyle(state?.error != nil ? .orange : .secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Toggle("Enabled", isOn: Binding {
                plugins.isEnabled(repo, entry)
            } set: { on in
                plugins.setEnabled(repoURL: repo.url, id: entry.id, on)
            })
            .labelsHidden()
            .disabled(!NuvioPlugins.usable(entry))
        }
        .frame(minHeight: 44)
    }

    private func subtitle(_ state: NuvioProviderState?) -> String {
        if !entry.enabled {
            return "Turned off by the repository"
        }
        if entry.disabled(on: NuvioPlugins.platform) {
            return "Not available on iOS"
        }
        if let error = state?.error {
            return state?.sha256 == nil ? error : "Kept the previous script: \(error)"
        }
        let types = entry.supportedTypes.isEmpty ? "Movies, TV" : entry.supportedTypes
            .map { $0 == .movie ? "Movies" : "TV" }.joined(separator: ", ")
        var parts = [types]
        if let version = entry.version {
            parts.append("v\(version)")
        }
        let languages = entry.contentLanguage.map(MediaLanguage.displayName)
        if !languages.isEmpty {
            parts.append(languages.joined(separator: ", "))
        }
        if entry.hasSettings {
            parts.append("Default settings")
        }
        return parts.joined(separator: " · ")
    }
}

/// The key alert's field: saves on submit.
private struct NuvioKeyField: View {
    @Environment(AppModel.self) private var app
    @State private var key = ""

    var body: some View {
        SecureField("API key", text: $key)
        Button("Save") {
            app.media.plugins.setTMDBKey(key)
        }
        Button("Cancel", role: .cancel) {}
    }
}

/// The Add sheet: the link field (Paste when empty, Preview when filled), the repository's card with its providers,
/// the third-party note and Add (or Update when it is already added).
struct NuvioAddRepositorySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    /// What the link holds: one repository, or each repository of a bundle.
    @State private var previews: [NuvioRepositoryPreview] = []
    /// Repositories of a bundle that could not be read, with why.
    @State private var skipped: [(link: String, why: String)] = []
    @State private var loading = false
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(
                        "Paste a plugin repository's link: a Nuvio manifest.json, a SkyStream repo.json, a bundle "
                            + "of repositories, or a GitHub repository page. CloudStream repositories can't be added: "
                            + "their extensions are Android code."
                    )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    field
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                    }
                    if !previews.isEmpty {
                        ForEach(previews, id: \.url) { preview in
                            card(preview.url, preview.manifest)
                        }
                        ForEach(skipped, id: \.link) { item in
                            Label("\(item.link): \(item.why)", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Label(NuvioPluginsView.note, systemImage: "exclamationmark.shield")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        addButton
                    }
                }
                .padding(20)
            }
            .themedBackground()
            .navigationTitle("Add repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("https://…/manifest.json, repo.json or github.com/…", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { Task { await load() } }
            Button(link.isEmpty ? "Paste" : "Preview") {
                if link.isEmpty {
                    link = UIPasteboard.general.string ?? ""
                }
                Task { await load() }
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func card(_ url: String, _ manifest: NuvioManifest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(manifest.name).font(.headline)
            Text(NuvioPluginsView.facts(manifest, url: url))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let description = manifest.description {
                Text(description).font(.subheadline).lineLimit(4)
            }
            let usable = manifest.providers.filter(NuvioPlugins.usable)
            Text(
                "\(usable.count) plugin\(usable.count == 1 ? "" : "s")"
                    + (usable.count < manifest.providers.count
                        ? " (\(manifest.providers.count - usable.count) not available on iOS or turned off)" : "")
            )
            .font(.subheadline)
            ForEach(usable.prefix(8)) { entry in
                Text("• \(entry.name)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var addButton: some View {
        let repos = app.media.plugins.repos
        let added = !previews.isEmpty && previews.allSatisfy { p in repos.contains { $0.url == p.url } }
        return Button {
            guard !previews.isEmpty else { return }
            adding = true
            Task {
                for preview in previews {
                    await app.media.plugins.add(url: preview.url, manifest: preview.manifest, text: preview.text)
                }
                Haptics.play(.success)
                adding = false
                dismiss()
            }
        } label: {
            Group {
                if adding {
                    ProgressView().tint(.white)
                } else {
                    Text(
                        added ? (previews.count == 1 ? "Update repository" : "Update repositories")
                            : previews.count == 1 ? "Add" : "Add \(previews.count) repositories"
                    )
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Capsule().fill(Color.accentColor))
        }
        .buttonStyle(.plain)
        .disabled(adding)
    }

    private func load() async {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        loading = true
        error = nil
        previews = []
        skipped = []
        defer { loading = false }
        if let kind = RepositoryLinkCheck.kind(url: text) {
            error = RepositoryLinkCheck.message(kind, field: .plugins)
            return
        }
        do {
            for (link, result) in try await app.media.plugins.previews(text) {
                switch result {
                case let .success(preview): previews.append(preview)
                case let .failure(why): skipped.append((link, why.localizedDescription))
                }
            }
            if previews.isEmpty {
                error = skipped.isEmpty ? RepositoryLinkCheck.message(.unusable, field: .plugins)
                    : skipped.map { "\($0.link): \($0.why)" }.joined(separator: "\n")
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
