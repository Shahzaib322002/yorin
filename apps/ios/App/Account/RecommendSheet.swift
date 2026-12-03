import MangaData
import SwiftUI
import YorinAccount

/// "Recommend to a friend" from a manga or media title page: pick friends, add a note, send.
struct RecommendSheet: View {
    let item: SharedTitle
    /// `manga`, `anime`, `movie` or `tv`.
    let kind: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        let friends = app.account.acceptedFriends
        List {
            Section {
                HStack(spacing: 12) {
                    CoverImage(url: item.cover).frame(width: 44)
                    Text(item.title).font(.headline).lineLimit(2)
                }
                TextField("Add a note (optional)", text: $note, axis: .vertical)
                    .lineLimit(2 ... 5)
                    .onChange(of: note) { _, text in
                        if text.count > 280 { note = String(text.prefix(280)) }
                    }
            }
            .themedRows()
            Section {
                if friends.isEmpty {
                    Text("Add friends in Settings › Yorin account › Friends first.").foregroundStyle(.secondary)
                }
                ForEach(friends) { friend in
                    Button {
                        if chosen.contains(friend.userID) {
                            chosen.remove(friend.userID)
                        } else {
                            chosen.insert(friend.userID)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            AccountAvatar(url: friend.avatarURL.flatMap(URL.init(string:)), name: friend.displayName, size: 34)
                            Text(friend.displayName.isEmpty ? "Friend" : friend.displayName).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: chosen.contains(friend.userID) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(chosen.contains(friend.userID) ? Color.accentColor : .secondary)
                        }
                    }
                    .accessibilityAddTraits(chosen.contains(friend.userID) ? .isSelected : [])
                }
            } header: {
                Text("Send to")
            } footer: {
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("Recommend")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if sending {
                    ProgressView()
                } else {
                    Button("Send") { send() }.disabled(chosen.isEmpty)
                }
            }
        }
        .task {
            if app.account.friends.isEmpty {
                await app.account.refreshSocial()
            }
        }
    }

    private func send() {
        let targets = app.account.acceptedFriends.filter { chosen.contains($0.userID) }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await app.account.recommend(item, kind: kind, to: targets, note: note)
                Haptics.play(.success)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

extension SharedTitle {
    init(manga: MangaRecord) {
        self.init(
            title: manga.title,
            cover: manga.thumbnailURL,
            itemKey: CloudKeys.manga(source: manga.source, url: manga.url),
            sourceID: manga.source,
            url: manga.url
        )
    }

    init(media: MediaRecord, externalIDs: [String: String]) {
        self.init(
            title: media.title,
            cover: media.thumbnailURL,
            itemKey: CloudKeys.media(source: media.sourceID, url: media.url),
            externalIDs: externalIDs.filter { ["anilist", "mal", "tmdb", "imdb"].contains($0.key) },
            sourceID: media.sourceID,
            url: media.url
        )
    }
}

/// A recommendation about to be written, for `.sheet(item:)`.
struct RecommendTarget: Identifiable {
    let id = UUID()
    let item: SharedTitle
    let kind: String
}
