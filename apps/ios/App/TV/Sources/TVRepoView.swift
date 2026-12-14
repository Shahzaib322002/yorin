import MangaData
import MediaRuntime
import SwiftUI

/// One repository's sources, video types only, with Install, Update or Installed per row.
struct TVRepoView: View {
    let repo: MediaSourceRepoRecord
    let model: TVSourcesModel
    @Environment(TVModel.self) private var app
    @State private var phase = Phase.loading
    @State private var failure: String?

    enum Phase {
        case loading
        case loaded([MediaRepoEntry])
        case failed(String)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space3) {
                TVHeader(title: TVSourcesView.repoName(repo), subtitle: MediaRepoInput.formatLabel(repo.kind))
                switch phase {
                case .loading:
                    VStack(spacing: TVTheme.space2) {
                        ForEach(0 ..< 5, id: \.self) { _ in TVListRowSkeleton() }
                    }
                case let .failed(message):
                    TVInlineError(message: message) { Task { await load() } }
                case let .loaded(entries):
                    if entries.isEmpty {
                        TVEmptyState(
                            systemImage: "tray",
                            title: "Nothing to install",
                            detail: "This repository has no video sources this app can run.",
                            actionTitle: "Reload"
                        ) { Task { await load() } }
                    } else {
                        VStack(spacing: TVTheme.space2) {
                            ForEach(entries) { row($0) }
                        }
                        .focusSection()
                    }
                }
                if let failure {
                    TVInlineError(message: failure)
                }
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.trailing, TVTheme.safeSide)
            .padding(.vertical, TVTheme.safeVertical)
            .frame(maxWidth: 1700, alignment: .leading)
        }
        .modifier(TVRestoreFocus(target: { () -> TVFocusID? in
            if case let .loaded(entries) = phase, let first = entries.first {
                return .item("entry.\(first.id)")
            }
            return nil
        }()))
        .task { await load() }
    }

    private var firstID: Int64? {
        if case let .loaded(entries) = phase {
            return entries.first?.id
        }
        return nil
    }

    private func row(_ entry: MediaRepoEntry) -> some View {
        let installed = app.media.sources.contains { $0.id == entry.id }
        let update = model.updates.contains(entry.id)
        let busy = model.busy.contains(entry.id)
        let language = entry.lang == "all" || entry.lang == "multi" ? "Multi"
            : (Locale.current.localizedString(forLanguageCode: entry.lang) ?? entry.lang)
        return TVListRow(
            id: "entry.\(entry.id)",
            title: entry.name,
            detail: [language, entry.types.map(TVSourcesView.typeName).joined(separator: ", "), "v\(entry.version)"]
                .filter { !$0.isEmpty }.joined(separator: "  ·  "),
            trailing: busy ? "Installing…" : (update ? "Update" : (installed ? "Installed" : "Install")),
            badge: entry.isSupported ? nil : "Needs a newer Yorin",
            first: entry.id == firstID
        ) {
            guard !busy, !installed || update, entry.isSupported else { return }
            Task {
                do {
                    try await model.install(entry, app: app)
                    failure = nil
                } catch {
                    failure = "Couldn't install \(entry.name): \(TVPlayerModel.text(error))"
                }
            }
        }
    }

    private func load() async {
        phase = .loading
        do {
            #if DEBUG
                if TVSeed.enabled {
                    try await TVSeed.gate()
                    if let entries = TVSeed.repoEntries {
                        phase = .loaded(entries)
                        return
                    }
                }
            #endif
            guard let url = URL(string: repo.url) else { throw TVSourcesError.message("This address isn't valid.") }
            let index = try await app.media.manager.fetchIndex(url, reload: true)
            let wanted: Set = ["anime", "movie", "movies", "tv", "series"]
            phase = .loaded(index.entries.filter {
                $0.types.isEmpty || !wanted.isDisjoint(with: $0.types.map { $0.lowercased() })
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }
}
