import MangaData
import SwiftUI

/// The details page's personal rows, under the header: the reader's score and private note,
/// the binge queue and top lists, then the page bookmarks (tap to open the page, swipe to delete).
struct PersonalDetailsRows: View {
    let manga: MangaRecord
    let chapters: [ChapterRecord]

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var editingNote = false
    @State private var showingBookmarks = true

    private var store: PersonalStore {
        .shared
    }

    var body: some View {
        let key = SeriesKey(manga)
        let rating = store.rating(key)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                scoreMenu(rating, key: key)
                Button {
                    editingNote = true
                } label: {
                    Label(rating.note.isEmpty ? "Add note" : "Edit note", systemImage: "note.text")
                }
                .accessibilityIdentifier("personal-note")
                Group {
                    BingeQueueButton(manga: manga)
                    TopListMenu(manga: manga)
                }
                .labelStyle(.iconOnly)
                Spacer(minLength: 0)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
            if !rating.note.isEmpty {
                Text(rating.note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .onTapGesture { editingNote = true }
                    .accessibilityLabel("Your note: \(rating.note)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .sheet(isPresented: $editingNote) {
            PersonalNoteEditor(title: manga.title, rating: rating) { store.setRating($0, for: key) }
                .presentationDetents([.medium])
        }
        bookmarkRows(key)
    }

    private func scoreMenu(_ rating: PersonalRating, key: SeriesKey) -> some View {
        Menu {
            Picker("Your score", selection: Binding(
                get: { rating.score ?? 0 },
                set: { score in
                    Haptics.play(.selection)
                    var updated = rating
                    updated.score = score > 0 ? score : nil
                    store.setRating(updated, for: key)
                    Task { await app.tracking.personalScoreChanged(manga, app: app) }
                }
            )) {
                ForEach(PersonalRating.scores.reversed(), id: \.self) { Text("\($0)").tag($0) }
                Text("No score").tag(0)
            }
        } label: {
            Label(rating.score.map { "\($0)/10" } ?? "Rate", systemImage: rating.score == nil ? "star" : "star.fill")
        }
        .accessibilityLabel("Your score")
        .accessibilityValue(rating.score.map { "\($0) out of 10" } ?? "Not rated")
        .accessibilityIdentifier("personal-score")
    }

    @ViewBuilder
    private func bookmarkRows(_ key: SeriesKey) -> some View {
        let bookmarks = PageBookmarkLogic.sorted(store.bookmarks(for: key), chapters: chapters)
        if !bookmarks.isEmpty {
            DisclosureGroup(isExpanded: $showingBookmarks) {
                ForEach(bookmarks) { bookmark in
                    Button { open(bookmark) } label: { PageBookmarkRow(bookmark: bookmark) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                store.removeBookmark(id: bookmark.id)
                            }
                        }
                        .accessibilityAction(named: "Delete") { store.removeBookmark(id: bookmark.id) }
                }
            } label: {
                Label("Page bookmarks (\(bookmarks.count))", systemImage: "bookmark.square")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(palette.primary)
            .accessibilityIdentifier("page-bookmarks")
        }
    }

    private func open(_ bookmark: PageBookmark) {
        guard let mangaID = manga.id,
              let chapterID = chapters.first(where: { $0.url == bookmark.chapterURL })?.id else { return }
        app.continuity.setResumePage(bookmark.page, chapterID: chapterID)
        navigate(.reader(mangaID: mangaID, chapterID: chapterID))
    }
}

/// One page bookmark: the chapter and page, and its note.
private struct PageBookmarkRow: View {
    let bookmark: PageBookmark

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(bookmark.chapterName) · Page \(bookmark.page + 1)")
                .font(.subheadline)
                .foregroundStyle(Color.primary)
            if !bookmark.note.isEmpty {
                Text(bookmark.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the page")
    }
}

/// Edits the private note (and shows the score being kept).
private struct PersonalNoteEditor: View {
    let title: String
    let rating: PersonalRating
    let save: (PersonalRating) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("A few words for yourself", text: $note, axis: .vertical)
                        .lineLimit(4 ... 10)
                } footer: {
                    Text("Private: only on your devices. \(note.count)/\(PersonalRating.noteLimit)")
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = rating
                        updated.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        save(updated)
                        dismiss()
                    }
                }
            }
            .onAppear { note = rating.note }
        }
    }
}

enum PageBookmarkLogic {
    /// In reading order: by chapter (oldest first, as `chapters` source order says), then page.
    /// Bookmarks of chapters no longer listed go last.
    static func sorted(_ bookmarks: [PageBookmark], chapters: [ChapterRecord]) -> [PageBookmark] {
        let order = Dictionary(chapters.map { ($0.url, $0.sourceOrder) }) { first, _ in first }
        return bookmarks.sorted { lhs, rhs in
            let left = order[lhs.chapterURL] ?? Int.min
            let right = order[rhs.chapterURL] ?? Int.min
            return left != right ? left > right : lhs.page < rhs.page
        }
    }
}
