import MangaData
import SwiftUI

/// Browse's green, amber or red dot on a source's icon, from its recent requests. Nothing
/// shows for a source that has not been used yet.
struct SourceHealthDotView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app

    var body: some View {
        if let dot = app.health.status(sourceID).dot {
            Circle()
                .fill(dot.color)
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                .accessibilityLabel(dot.accessibilityLabel)
        }
    }
}

extension SourceHealthDot {
    var color: Color {
        switch self {
        case .green: .green
        case .amber: .orange
        case .red: .red
        }
    }
}

/// The library series on a struggling source, each with "Find on another source": a search of
/// the saved migration sources by its title, which leads into the migration flow.
struct SourceHealthAffectedSeries: View {
    let series: [LibraryManga]

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var expanded = false

    private var sorted: [LibraryManga] {
        series.sorted { $0.manga.title.localizedCaseInsensitiveCompare($1.manga.title) == .orderedAscending }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(sorted) { item in
                HStack(spacing: 10) {
                    CoverImage(
                        url: item.manga.coverURL,
                        referer: app.referer(sourceID: item.manga.source),
                        cornerRadius: 4
                    )
                    .frame(width: 30)
                    Text(item.manga.title)
                        .font(.footnote)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Find on another source", systemImage: "magnifyingglass") {
                        navigate(.migrateManga(id: item.id))
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Find on another source") { navigate(.migrateManga(id: item.id)) }
            }
        } label: {
            Text(series.count == 1 ? "1 affected series" : "\(series.count) affected series")
                .font(.caption.weight(.semibold))
        }
    }
}

/// "Find on another source" for one library series: its title searched across the saved
/// migration sources straight away, then the usual migrate or copy choice.
struct MangaMigrationView: View {
    let mangaID: Int64

    @Environment(AppModel.self) private var app
    @State private var manga: MangaRecord?
    @State private var missing = false

    var body: some View {
        if let manga {
            MigrationSearchView(manga: manga, quickStart: true)
        } else if missing {
            ContentUnavailableView("Series not found", systemImage: "questionmark.folder")
        } else {
            ProgressView()
                .task {
                    manga = try? await app.database.manga(id: mangaID)
                    missing = manga == nil
                }
        }
    }
}
