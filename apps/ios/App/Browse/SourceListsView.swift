import AixRuntime
import ExtensionRuntime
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
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @State private var lists = AidokuSourceLists.shared
    @State private var names: [String: String] = [:]
    @State private var newURL = ""
    @State private var adding = false
    @State private var addError: String?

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
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else {
            addError = "Enter a list's full URL."
            return
        }
        guard !lists.urls.contains(trimmed), !preferences.extensionRepositories.contains(trimmed) else {
            addError = "This list is already added."
            return
        }
        adding = true
        defer { adding = false }
        addError = nil
        do {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            let (data, _) = try await URLSession.shared.data(for: request)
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
        } catch {
            addError = error.localizedDescription
        }
    }
}
