import MangaData
import SwiftUI

@MainActor
extension SuggestionDraft {
    /// The draft for a manga on its details page.
    init(_ manga: MangaRecord, sourceName: String, referer: String?) {
        self.init(
            sourceID: manga.source,
            sourceName: sourceName,
            mangaURL: manga.url,
            title: manga.title,
            coverURL: manga.thumbnailURL,
            genre: manga.genre
        )
        localCoverURL = manga.coverURL
        self.referer = referer
    }
}

/// "Suggest to a friend" in the manga details "⋯" menu: only while signed in to the Arena,
/// and never for local manga, which the friend couldn't open.
struct SuggestMenuButton: View {
    let manga: MangaRecord?
    let sourceName: String
    /// Opens the suggest sheet for the draft.
    let suggest: @MainActor (SuggestionDraft) -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if let manga, manga.source != LocalSource.sourceID, SuggestionsStore.shared.isAvailable {
            Button("Suggest to a friend", systemImage: "paperplane") {
                suggest(SuggestionDraft(
                    manga,
                    sourceName: sourceName,
                    referer: app.referer(sourceID: manga.source)
                ))
            }
        }
    }
}

extension View {
    /// Shows `SuggestionsStore.toast` at the top for a few seconds.
    func suggestionToast() -> some View {
        modifier(SuggestionToast())
    }
}

/// Pick friends, add a note, send.
struct SuggestSheet: View {
    let draft: SuggestionDraft

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var chosen: Set<String> = []
    @State private var note = ""
    @State private var sending = false
    private var store: SuggestionsStore {
        .shared
    }

    var body: some View {
        let friends = store.friendsToSuggest
        List {
            Section {
                HStack(spacing: 12) {
                    CoverImage(url: draft.localCoverURL ?? draft.coverURL, referer: draft.referer, cornerRadius: 6)
                        .frame(width: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(draft.title).font(.headline).lineLimit(2)
                        if let source = draft.sourceName {
                            Text(source).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Friends") {
                if friends.isEmpty {
                    Text("Nobody else is in the Arena yet.").foregroundStyle(.secondary)
                }
                ForEach(friends) { friend in
                    friendRow(friend)
                }
            }
            Section {
                TextField("Add a note (optional)", text: $note, axis: .vertical)
                    .lineLimit(2 ... 4)
                    .onChange(of: note) { _, value in
                        if value.count > SuggestionDraft.maxNote {
                            note = String(value.prefix(SuggestionDraft.maxNote))
                        }
                    }
            } footer: {
                Text("\(note.count)/\(SuggestionDraft.maxNote)").monospacedDigit()
            }
        }
        .navigationTitle("Suggest to a friend")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if sending {
                    ProgressView()
                } else {
                    Button("Send") { send() }
                        .disabled(chosen.isEmpty)
                }
            }
        }
        .onAppear {
            if friends.count == 1, let only = friends.first {
                chosen = [only.id]
            }
        }
    }

    private func friendRow(_ friend: ArenaPlayer) -> some View {
        let selected = chosen.contains(friend.id)
        return Button {
            Haptics.play(.selection)
            if selected {
                chosen.remove(friend.id)
            } else {
                chosen.insert(friend.id)
            }
        } label: {
            HStack(spacing: 12) {
                FriendsAvatar(
                    name: friend.name,
                    url: friend.avatarURL,
                    size: 36,
                    color: store.friendsColor(friend.id, palette: palette)
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(friend.name).font(.body.weight(.semibold))
                    if let title = friend.title {
                        Text(title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? palette.primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func send() {
        sending = true
        Task {
            let ids = store.friendsToSuggest.map(\.id).filter(chosen.contains)
            let sent = await store.send(draft, to: ids, note: note)
            sending = false
            if sent {
                dismiss()
            }
        }
    }
}

extension SuggestionsStore {
    /// A player's colour in the Arena.
    func friendsColor(_ id: String, palette: Palette) -> Color {
        FriendsStore.shared.arena?.cardColor(for: id, palette: palette) ?? palette.primary
    }
}

/// A capsule at the top with the store's latest message.
private struct SuggestionToast: ViewModifier {
    private var store: SuggestionsStore {
        .shared
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message = store.toast {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassBackground(in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.top, 8)
                    .padding(.horizontal, 16)
                    .toastTransition(edge: .top)
                    .onTapGesture { store.toast = nil }
                    .task(id: message) {
                        AccessibilityNotification.Announcement(message).post()
                        try? await Task.sleep(for: .seconds(2.8))
                        if store.toast == message {
                            store.toast = nil
                        }
                    }
            }
        }
        .motionAnimation(.snappy, value: store.toast)
    }
}
