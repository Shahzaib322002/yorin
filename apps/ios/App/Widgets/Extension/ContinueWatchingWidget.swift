import SwiftUI
import WidgetKit

/// "Continue Watching": the title left off, its episode and time left, and a progress bar. Small shows the
/// first title; medium the first three. Tapping a row opens that title in the app (`yorin://media/<id>`).
struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ContinueWatching", provider: WidgetDataProvider()) { entry in
            ContinueWatchingView(entry: entry)
        }
        .configurationDisplayName("Continue Watching")
        .description("Pick up where you left off.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ContinueWatchingView: View {
    var entry: WidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let items = entry.data.continueWatching
        if items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("Continue Watching", systemImage: "play.circle")
                    .font(.headline)
                Text("Nothing in progress. Start an episode and it shows up here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(URL(string: "yorin://"))
        } else if family == .systemSmall {
            ContinueWatchingRow(item: items[0])
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Label("Continue Watching", systemImage: "play.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(items.prefix(3))) { item in
                    ContinueWatchingRow(item: item)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct ContinueWatchingRow: View {
    var item: WidgetContinueWatchingItem

    var body: some View {
        Link(destination: item.deepLink ?? URL(string: "yorin://")!) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                ProgressView(value: item.progress)
                    .tint(.accentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}
