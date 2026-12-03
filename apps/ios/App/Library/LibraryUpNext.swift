import MangaData
import SwiftUI

/// The library's up next row: new chapters of series read lately. Tapping a card opens the
/// reader at the next chapter; holding it offers the series and marking chapters read.
struct UpNextRow: View {
    let entries: [UpNextEntry]
    let referer: (UpNextEntry) -> String?

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate

    var body: some View {
        LibraryRowHeader(title: "Up next")
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(entries) { entry in
                    Button {
                        if let chapterID = entry.next.id {
                            navigate(.reader(mangaID: entry.id, chapterID: chapterID))
                        }
                    } label: {
                        UpNextCard(entry: entry, referer: referer(entry))
                    }
                    .buttonStyle(PressableStyle())
                    .contextMenu { menu(entry) }
                    .accessibilityHint("Opens the reader")
                    .accessibilityAction(named: "Open series") { navigate(.manga(id: entry.id)) }
                    .accessibilityAction(named: "Mark \(entry.next.name) as read") { markRead([entry.next]) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func menu(_ entry: UpNextEntry) -> some View {
        Button("Open series", systemImage: "book") { navigate(.manga(id: entry.id)) }
        Button("Mark \(entry.next.name) as read", systemImage: "eye") { markRead([entry.next]) }
        if entry.newCount > 1 {
            Button("Mark \(entry.newCount) new chapters as read", systemImage: "eye.fill") {
                markRead(entry.newChapters)
            }
        }
    }

    private func markRead(_ chapters: [ChapterRecord]) {
        Haptics.play(.toggle)
        Task {
            try? await app.database.setRead(chapterIDs: chapters.compactMap(\.id), true)
            app.tracking.chaptersMarkedRead(chapters, app: app)
        }
    }
}

/// A series in the up next row: the cover with how many chapters are new, the title and the
/// chapter it opens at.
struct UpNextCard: View {
    let entry: UpNextEntry
    let referer: String?

    @Environment(\.palette) private var palette
    /// Wider at large text sizes, so the title has room to wrap.
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: entry.item.manga.coverURL, referer: referer, cornerRadius: 8)
                .coverFrame(cornerRadius: 8)
                .overlay(alignment: .topLeading) {
                    Text("+\(entry.newCount)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(palette.onPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(palette.primary, in: Capsule())
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .padding(6)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(6)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.item.manga.displayTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2, reservesSpace: true)
                Text(entry.next.name)
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
                    .adaptiveLineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: min(width, 180))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.item.manga.displayTitle)
        .accessibilityValue("\(entry.newCount) new, next \(entry.next.name)")
    }
}
