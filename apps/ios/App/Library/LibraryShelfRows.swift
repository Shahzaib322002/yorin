import MangaData
import SwiftUI

/// A smart shelf in the library: its series as continue reading cards, with a line that suits
/// the shelf under each title.
struct SmartShelfRow: View {
    let shelf: SmartShelf
    let items: [LibraryManga]
    let referer: (LibraryManga) -> String?

    var body: some View {
        let shelved = SmartShelfLogic.items(items, shelf, now: .now)
        if !shelved.isEmpty {
            LibraryRowHeader(title: shelf.section.title)
            LibraryCardScroller(items: shelved, referer: referer, subtitle: subtitle)
        }
    }

    private func subtitle(_ item: LibraryManga) -> String? {
        switch shelf {
        case .caughtUp:
            return "All \(item.totalChapters) read"
        case .newChapters, .almostFinished:
            return nil
        case .untouched:
            let since = item.lastRead > 0 ? item.lastRead : item.manga.dateAdded
            let days = Int((Millis.now - since) / SmartShelfLogic.day)
            return item.lastRead > 0 ? "Read \(days) days ago" : "Added \(days) days ago"
        }
    }
}

/// The binge queue in the library: queued library series in the reader's order, with a link
/// to reorder them.
struct BingeQueueRow: View {
    let items: [LibraryManga]
    let referer: (LibraryManga) -> String?

    var body: some View {
        let queued = BingeQueueView.queued(PersonalStore.shared.queue, items: items)
        if !queued.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                LibraryRowHeader(title: LibrarySection.queue.title)
                Spacer()
                NavigationLink("Edit", value: Route.bingeQueue)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .accessibilityLabel("Edit binge queue")
            }
            LibraryCardScroller(items: queued, referer: referer) { _ in nil }
        }
    }
}

/// A horizontal row of library cards that open the series (beside the details column on iPad),
/// each with the queue in its menu.
struct LibraryCardScroller: View {
    let items: [LibraryManga]
    let referer: (LibraryManga) -> String?
    let subtitle: (LibraryManga) -> String?

    @Environment(\.libraryOpener) private var opener

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    card(item)
                        .contextMenu { BingeQueueButton(manga: item.manga) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func card(_ item: LibraryManga) -> some View {
        let label = ContinueReadingCard(item: item, referer: referer(item), subtitle: subtitle(item))
        if let opener {
            Button { opener.open(item.id) } label: { label }
                .buttonStyle(PressableStyle())
        } else {
            NavigationLink(value: Route.manga(id: item.id)) { label }
                .buttonStyle(PressableStyle())
        }
    }
}

/// "Add to queue" or "Remove from queue", for context menus and the details page.
struct BingeQueueButton: View {
    let manga: MangaRecord

    var body: some View {
        let store = PersonalStore.shared
        let key = SeriesKey(manga)
        if store.isQueued(key) {
            Button("Remove from queue", systemImage: "text.badge.minus") {
                Haptics.play(.toggle)
                store.removeFromQueue(key)
            }
        } else {
            Button("Add to queue", systemImage: "text.badge.plus") {
                Haptics.play(.toggle)
                // The first series queued brings the queue's row back if it was hidden.
                if store.queue.isEmpty {
                    LibrarySectionsStore.shared.set(.queue, on: true)
                }
                store.toggleQueued(key)
            }
        }
    }
}
