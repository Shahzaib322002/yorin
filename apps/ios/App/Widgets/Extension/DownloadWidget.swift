import ActivityKit
import SwiftUI
import WidgetKit

/// The active downloads: title, progress, speed and time left. Small shows the first download; medium the
/// first three. Tapping one opens the app.
struct DownloadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Downloads", provider: WidgetDataProvider()) { entry in
            DownloadWidgetView(entry: entry)
        }
        .configurationDisplayName("Downloads")
        .description("How your downloads are doing.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DownloadWidgetView: View {
    var entry: WidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let items = entry.data.downloads
        if items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("Downloads", systemImage: "arrow.down.circle")
                    .font(.headline)
                Text("Nothing downloading right now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(URL(string: "yorin://"))
        } else if family == .systemSmall {
            DownloadRow(item: items[0])
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Label("Downloads", systemImage: "arrow.down.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(items.prefix(3))) { item in
                    DownloadRow(item: item)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct DownloadRow: View {
    var item: WidgetDownloadItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(.headline)
                .lineLimit(1)
            Text([item.state, item.speed, item.timeLeft].compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            ProgressView(value: item.progress)
                .tint(.accentColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A download's Live Activity: the lock screen and Dynamic Island show its title, progress and speed while it
/// runs. The app starts it when a download starts and ends it when the download finishes, fails or pauses.
struct DownloadLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                Text(context.attributes.title)
                    .font(.headline)
                    .lineLimit(1)
                Text([context.state.speed, context.state.timeLeft].compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: context.state.progress)
                    .tint(.accentColor)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int((context.state.progress * 100).rounded(.down)))%")
                        .font(.caption.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: context.state.progress)
                        .tint(.accentColor)
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle")
            } compactTrailing: {
                Text("\(Int((context.state.progress * 100).rounded(.down)))%")
                    .font(.caption2.weight(.semibold))
            } minimal: {
                Image(systemName: "arrow.down.circle")
            }
        }
    }
}
