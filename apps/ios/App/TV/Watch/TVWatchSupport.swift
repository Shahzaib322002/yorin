import MediaCore
import MediaRuntime
import SwiftUI

/// A session on its way to the full-screen player.
struct TVPresentedPlayback: Identifiable {
    let id = UUID()
    let session: PlaybackSession
}

/// Where to watch, open for an episode.
struct TVPickerContext {
    let lookup: StreamLookup
    let episodeID: Int64?
    let episodeLabel: String
}

/// The provider each title last played on (Continue with …), kept on this device.
enum TVStreamMemory {
    private static func key(_ mediaID: Int64?) -> String {
        "tv_last_provider_\(mediaID ?? 0)"
    }

    static func label(mediaID: Int64?) -> String? {
        UserDefaults.standard.string(forKey: key(mediaID))
    }

    static func remember(_ provider: String, mediaID: Int64?) {
        UserDefaults.standard.set(provider, forKey: key(mediaID))
    }
}

/// "Choose another match": the source's own search for the title, editable, best AniList score first.
struct TVMatchSheet: View {
    let model: TVTitleModel
    @Environment(TVModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MediaItem]?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    Text(failure)
                } else if let results {
                    if results.isEmpty {
                        Text("No results for “\(query)”.")
                    }
                    ForEach(results) { item in
                        Button {
                            dismiss()
                            Task { await model.chooseEntry(item, app: app) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.title)
                                if let caption = [item.year, item.type].compactMap(\.self)
                                    .joined(separator: " · ") as String?,
                                   !caption.isEmpty {
                                    Text(caption).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Choose another match")
            .searchable(text: $query)
            .onSubmit(of: .search) { Task { await search() } }
            .task {
                query = model.catalog?.romaji ?? model.item.title
                await search()
            }
        }
    }

    private func search() async {
        results = nil
        failure = nil
        do {
            results = try await model.searchEntries(query, app: app)
        } catch {
            failure = TVPlayerModel.text(error)
        }
    }
}
