import AixRuntime
import ExtensionRuntime
import MangaCore
import Observation
import SwiftUI

/// The Aidoku source lists the user added. JavaScript repositories stay in `AppPreferences`.
@MainActor
@Observable
final class AidokuSourceLists {
    static let shared = AidokuSourceLists()
    private static let key = "aidokuSourceLists"

    var urls: [String] {
        didSet { UserDefaults.standard.set(urls, forKey: Self.key) }
    }

    init() {
        urls = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
    }

    /// One-time migration: older versions used a built-in list when none was saved. If nothing was ever saved,
    /// the lists the installed sources came from are written down once so they keep updating.
    func adoptImplicitLists(installedFrom lists: [URL]) {
        guard UserDefaults.standard.object(forKey: Self.key) == nil else { return }
        var seen = Set<String>()
        urls = lists.map(\.absoluteString).filter { seen.insert($0).inserted }
    }
}

/// One list on the source lists page.
private struct ListRow: Identifiable, Hashable {
    let url: String
    let runtime: SourceRuntimeKind

    var id: String {
        "\(runtime.rawValue) \(url)"
    }
}

/// Aidoku's "Source Lists" page, for both kinds of list: JavaScript extension repositories and
/// Aidoku source lists. Adding a URL fetches it and works out which kind it is. The languages
/// shown in Browse and the sources page are set here too.
struct ExtensionSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    /// Lists being removed, waiting for "also remove its sources?".
    @State private var removing: [ListRow] = []
    /// Installed packages (entry IDs, `js:`/`aix:`) per list address.
    @State private var installedByList: [String: [String]] = [:]
    @Environment(\.palette) private var palette
    @State private var lists = AidokuSourceLists.shared
    @State private var names: [String: String] = [:]
    @State private var newURL = ""
    @State private var adding = false
    @State private var addError: String?
    @State private var addErrorKind: RepositoryLinkCheck.Kind?
    @State private var showsWhatToAdd = false
    @Environment(\.navigate) private var navigate
    @Environment(\.dismiss) private var dismiss

    static let commonLanguages = [
        "all", "en", "es", "fr", "de", "it", "pt-BR", "ru", "ja", "ko", "zh-Hans", "zh-Hant", "id", "vi", "tr",
        "ar", "th", "pl",
    ]

    private var rows: [ListRow] {
        lists.urls.map { ListRow(url: $0, runtime: .aidoku) }
            + preferences.extensionRepositories.map { ListRow(url: $0, runtime: .javaScript) }
    }

    var body: some View {
        Form {
            Section {
                ForEach(rows) { row in
                    listRow(row)
                }
                .onDelete(perform: delete)
            } header: {
                Text("Source lists")
            } footer: {
                Text("Aidoku source lists (index.min.json) and JavaScript extension repositories (index.json).")
            }
            .themedRows()
            Section {
                TextField("https://…/index.min.json", text: $newURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .onSubmit { Task { await add() } }
                Button {
                    Task { await add() }
                } label: {
                    HStack {
                        Text("Add list")
                        if adding {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(adding || newURL.trimmingCharacters(in: .whitespaces).isEmpty)
                if let addError {
                    Label(addError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if addErrorKind == .aniyomi {
                    Button("Open Add-ons and plugins") {
                        dismiss()
                        navigate(.mediaSourcesSection(.addons))
                    }
                }
                whatToAdd
            } header: {
                Text("Add a list")
            } footer: {
                FindRepositoriesButton()
            }
            .themedRows()
            languagesSection
        }
        .themedBackground()
        .navigationTitle("Source lists")
        .task { await loadNames() }
        .task { await loadInstalled() }
        .confirmationDialog(
            removing.count == 1 ? "Remove this list?" : "Remove \(removing.count) lists?",
            isPresented: Binding { !removing.isEmpty } set: {
                if !$0 {
                    removing = []
                }
            },
            titleVisibility: .visible
        ) {
            let packages = removing.flatMap { installedByList[$0.url] ?? [] }
            Button(
                "Remove and its \(packages.count) installed source\(packages.count == 1 ? "" : "s")",
                role: .destructive
            ) {
                remove(removing, packages: packages)
            }
            Button("Remove, keep the sources") { remove(removing, packages: []) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Library titles from these sources stay in your library and can be migrated.")
        }
    }

    /// "What can I add here?": the kinds of links that work here, and where the others go.
    private var whatToAdd: some View {
        DisclosureGroup("What can I add here?", isExpanded: $showsWhatToAdd) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Yorin extension repositories (index.json)", systemImage: "checkmark.circle.fill")
                Label("Aidoku source lists (index.min.json)", systemImage: "checkmark.circle.fill")
                Label(
                    "Mihon and Tachiyomi repositories run through a Suwayomi server: connect one under Browse › Sources.",
                    systemImage: "arrow.right.circle"
                )
                Link("How to set up Suwayomi", destination: URL(string: "https://yorin.app/guides/suwayomi")!)
                    .padding(.leading, 28)
                Label("Aniyomi anime repositories work only in Yorin for Android.", systemImage: "xmark.circle")
                Label(
                    "Stremio add-ons and Nuvio or SkyStream plugins go under Add-ons and Plugins in the anime and TV sources.",
                    systemImage: "arrow.right.circle"
                )
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
        }
        .font(.subheadline)
    }

    private func listRow(_ row: ListRow) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.runtime == .aidoku ? "shippingbox" : "curlybraces")
                .font(.body.weight(.medium))
                .foregroundStyle(palette.onPrimary)
                .frame(width: 30, height: 30)
                .background(palette.primary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(names[row.url] ?? URL(string: row.url)?.host ?? row.url).lineLimit(1)
                    RuntimeTag(runtime: row.runtime)
                }
                Text(row.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .contextMenu {
            Button("Copy URL", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.url }
        }
    }

    private var languagesSection: some View {
        Section("Languages") {
            ForEach(Self.commonLanguages, id: \.self) { code in
                Toggle(SourceSections.languageName(code), isOn: Binding(
                    get: { preferences.enabledLanguages.contains(code) },
                    set: { enabled in
                        if enabled {
                            preferences.enabledLanguages.insert(code)
                        } else {
                            preferences.enabledLanguages.remove(code)
                        }
                    }
                ))
                .tint(palette.primary)
            }
        }
        .themedRows()
    }

    private func delete(_ offsets: IndexSet) {
        let removed = offsets.map { rows[$0] }
        if removed.contains(where: { !(installedByList[$0.url] ?? []).isEmpty }) {
            removing = removed
        } else {
            remove(removed, packages: [])
        }
    }

    private func loadInstalled() async {
        var map: [String: [String]] = [:]
        for installed in await app.extensions.installedExtensions() {
            map[installed.repository.absoluteString, default: []].append("js:\(installed.info.pkg)")
        }
        for installed in await app.aidoku.installedSources() {
            if let list = installed.list {
                map[list.absoluteString, default: []].append("aix:\(installed.entry.id)")
            }
        }
        // Keyed by the lists as the user saved them.
        installedByList = Dictionary(uniqueKeysWithValues: rows.map { row in
            (row.url, map.filter { ManageSourcesLogic.sameRepository($0.key, row.url) }.flatMap(\.value))
        })
    }

    private func remove(_ removed: [ListRow], packages: [String]) {
        removing = []
        Task {
            for id in packages {
                if id.hasPrefix("js:") {
                    try? await app.extensions.uninstall(pkg: String(id.dropFirst(3)))
                } else if id.hasPrefix("aix:") {
                    try? await app.aidoku.uninstall(id: String(id.dropFirst(4)))
                }
            }
            if !packages.isEmpty {
                await app.refreshSources()
            }
            await loadInstalled()
        }
        for row in removed {
            switch row.runtime {
            case .aidoku: lists.urls.removeAll { $0 == row.url }
            case .javaScript: preferences.extensionRepositories.removeAll { $0 == row.url }
            }
        }
    }

    /// Aidoku lists have names; repositories are shown by host.
    private func loadNames() async {
        for url in lists.urls where names[url] == nil {
            guard let address = URL(string: url),
                  let (data, _) = try? await URLSession.shared.data(from: address),
                  let list = try? AixSourceList(data: data, url: address) else { continue }
            names[url] = list.name
        }
    }

    private func add() async {
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        addErrorKind = nil
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else {
            addError = "Enter a list's full URL."
            return
        }
        if let kind = RepositoryLinkCheck.kind(url: trimmed) {
            refuse(kind)
            return
        }
        guard !lists.urls.contains(trimmed), !preferences.extensionRepositories.contains(trimmed) else {
            addError = "This list is already added."
            return
        }
        adding = true
        defer { adding = false }
        addError = nil
        var body: Data?
        do {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            let (data, response) = try await RepositoryRedirects.data(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, !(200 ..< 300).contains(status) {
                refuse(.unusable)
                return
            }
            body = data
            if AixSourceList.isAidokuList(data) {
                let list = try AixSourceList(data: data, url: url)
                names[trimmed] = list.name
                lists.urls.append(trimmed)
            } else if (try? JSONDecoder().decode([ExtensionInfo].self, from: data)) != nil {
                preferences.extensionRepositories.append(trimmed)
            } else {
                // Explains an old Aidoku list; anything else is not a list at all.
                _ = try AixSourceList(data: data, url: url)
            }
            newURL = ""
        } catch AixSourceList.Failure.legacyFormat {
            addError = AixSourceList.Failure.legacyFormat.localizedDescription
        } catch let error as URLError {
            addError = error.localizedDescription
        } catch {
            refuse(RepositoryLinkCheck.kind(url: trimmed, body: body))
        }
    }

    /// Explains why the link can't be added.
    private func refuse(_ kind: RepositoryLinkCheck.Kind) {
        addErrorKind = kind
        addError = RepositoryLinkCheck.message(kind, field: .manga)
    }
}
