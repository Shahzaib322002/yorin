import SwiftUI

/// Settings → Downloads: how much space downloads take, in total and for the largest series,
/// with delete. The download manager lists them all (sorted by size by default).
struct DownloadStorageSection: View {
    @Environment(AppModel.self) private var app
    @State private var model = DownloadsModel()
    @State private var deleting: DownloadedManga?

    static let shownSeries = 5

    var body: some View {
        Section {
            LabeledContent {
                if model.loaded {
                    Text(formattedSize(model.totalSize)).monospacedDigit()
                } else {
                    ProgressView()
                }
            } label: {
                SettingsLabel(
                    "Storage used",
                    subtitle: model.loaded ? summary : nil,
                    systemImage: "internaldrive.fill",
                    color: .gray
                )
            }
            ForEach(model.sorted(by: .size).prefix(Self.shownSeries)) { item in
                NavigationLink {
                    DownloadedMangaView(itemID: item.id, model: model)
                } label: {
                    DownloadedMangaRow(item: item)
                }
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
                }
                .accessibilityAction(named: "Delete downloads") { deleting = item }
            }
            if model.items.count > Self.shownSeries {
                NavigationLink("All \(model.items.count) series") { DownloadsView() }
            }
        } header: {
            Text("Storage")
        } footer: {
            if !model.items.isEmpty {
                Text("Largest first. Swipe a series to delete its downloads.")
            }
        }
        .themedRows()
        .confirmationDialog(
            "Delete all downloads of \(deleting?.title ?? "")?",
            isPresented: Binding(get: { deleting != nil }, set: {
                if !$0 {
                    deleting = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Delete \(deleting.map { formattedSize($0.size) } ?? "")", role: .destructive) {
                if let deleting {
                    withAnimation { model.delete(deleting, app: app) }
                }
            }
        }
        .task { await model.load(app: app) }
        .onChange(of: app.downloads.downloaded) { Task { await model.load(app: app) } }
    }

    private var summary: String {
        let series = model.items.count
        return "\(model.totalChapters) chapters in \(series) series"
    }
}
