import MangaData
import SwiftUI

/// The top bar's page bookmark button: bookmarks the page being read (asking for a note), or
/// removes its bookmark.
struct PageBookmarkControl: View {
    let model: ReaderModel
    let page: ReaderPage?

    var body: some View {
        let existing = page.flatMap { PageBookmarkLayer.existing($0, model: model) }
        ReaderControl(
            systemImage: existing == nil ? "bookmark.square" : "bookmark.square.fill",
            label: existing == nil ? "Bookmark page" : "Remove page bookmark",
            highlighted: existing != nil
        ) {
            guard let page else { return }
            Haptics.play(.toggle)
            if let existing {
                PersonalStore.shared.removeBookmark(id: existing.id)
            } else {
                model.bookmarkingPage = page
            }
        }
        .disabled(page == nil)
    }
}

/// Asks for the optional note of a page bookmark, then saves it.
struct PageBookmarkLayer: ViewModifier {
    @Bindable var model: ReaderModel
    @State private var note = ""

    func body(content: Content) -> some View {
        content
            .alert(
                model.bookmarkingPage.map { "Bookmark page \($0.index + 1)" } ?? "",
                isPresented: Binding(get: { model.bookmarkingPage != nil }, set: {
                    if !$0 {
                        model.bookmarkingPage = nil
                    }
                }),
                presenting: model.bookmarkingPage
            ) { page in
                TextField("Note (optional)", text: $note)
                Button("Cancel", role: .cancel) { model.bookmarkingPage = nil }
                Button("Save") {
                    save(page)
                    model.bookmarkingPage = nil
                }
            } message: { _ in
                Text("Find it again on the series' page.")
            }
            .onChange(of: model.bookmarkingPage?.id) { note = "" }
    }

    private func save(_ page: ReaderPage) {
        guard let manga = model.manga,
              let chapter = model.chapters.first(where: { $0.id == page.chapterID }) else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        PersonalStore.shared.addBookmark(PageBookmark(
            series: SeriesKey(manga),
            chapterURL: chapter.url,
            chapterName: chapter.name,
            page: page.index,
            note: String(trimmed.prefix(PersonalRating.noteLimit)),
            created: .now
        ))
        Haptics.play(.success)
        model.toast = "Page bookmarked"
    }

    /// The bookmark already on `page`, if any.
    @MainActor
    static func existing(_ page: ReaderPage, model: ReaderModel) -> PageBookmark? {
        guard let manga = model.manga,
              let chapter = model.chapters.first(where: { $0.id == page.chapterID }) else { return nil }
        let series = SeriesKey(manga)
        return PersonalStore.shared.bookmarks.first {
            $0.series == series && $0.chapterURL == chapter.url && $0.page == page.index
        }
    }
}
