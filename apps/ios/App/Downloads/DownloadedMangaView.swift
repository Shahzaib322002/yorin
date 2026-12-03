import SwiftUI

/// One downloaded manga: a header with its cover and totals, then each downloaded chapter with
/// its pages and size. Swipe a chapter to delete it, or delete them all.
struct DownloadedMangaView: View {
    let itemID: String
    let model: DownloadsModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate
    @State private var confirmingDeleteAll = false

    var body: some View {
        Group {
            if let item = model.items.first(where: { $0.id == itemID }) {
                content(item)
            } else {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle")
            }
        }
        .themedBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ item: DownloadedManga) -> some View {
        List {
            Section {
                header(item)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(item.chapters) { chapter in
                    Group {
                        if let mangaID = item.manga?.id, let chapterID = chapter.record?.id {
                            NavigationLink(value: Route.reader(mangaID: mangaID, chapterID: chapterID)) {
                                chapterRow(chapter, item: item)
                            }
                        } else {
                            chapterRow(chapter, item: item)
                        }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            withAnimation { model.delete([chapter], of: item, app: app) }
                        }
                    }
                }
            } header: {
                Text("\(item.chapters.count) chapter\(item.chapters.count == 1 ? "" : "s")")
            }
            .themedRows()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(item.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete all", systemImage: "trash", role: .destructive) { confirmingDeleteAll = true }
            }
        }
        .confirmationDialog(
            "Delete all downloads of \(item.title)?",
            isPresented: $confirmingDeleteAll,
            titleVisibility: .visible
        ) {
            Button("Delete \(formattedSize(item.size))", role: .destructive) {
                model.delete(item, app: app)
                dismiss()
            }
        }
    }

    private func header(_ item: DownloadedManga) -> some View {
        HStack(alignment: .top, spacing: 14) {
            CoverImage(
                url: item.manga?.coverURL,
                referer: item.manga.flatMap { app.referer(sourceID: $0.source) },
                cornerRadius: 8
            )
            .frame(width: 84)
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.headline).lineLimit(3)
                Label(item.sourceName ?? item.sourceFolder, systemImage: "safari")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Label(formattedSize(item.size), systemImage: "internaldrive")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let id = item.manga?.id {
                    Button("Open series") { navigate(.manga(id: id)) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }

    private func chapterRow(_ chapter: DownloadedChapter, item: DownloadedManga) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(chapter.title)
                    .font(.subheadline)
                    .foregroundStyle(chapter.record?.read == true ? .secondary : .primary)
                    .lineLimit(2)
                if let scanlator = chapter.record?.scanlator, !scanlator.isEmpty {
                    Text(scanlator).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(formattedSize(chapter.size)).font(.caption.monospacedDigit())
                Text("\(chapter.pageCount) pages").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
