import SwiftUI
import WidgetKit

/// The widgets: Continue Watching and the active downloads, plus the download Live Activity.
/// Reads only `WidgetSharedStore` (the App Group file the app publishes); nothing here touches the database.
@main
struct YorinWidgets: WidgetBundle {
    var body: some Widget {
        ContinueWatchingWidget()
        DownloadWidget()
        DownloadLiveActivityWidget()
    }
}

/// One timeline entry: the last published data, or the sample while the widget is being added.
struct WidgetEntry: TimelineEntry {
    var date: Date
    var data: WidgetSharedData
}

/// The provider every widget shares: the published data, refreshed on its own after a minute (the app also
/// reloads the timelines whenever it publishes, throttled).
struct WidgetDataProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry {
        WidgetEntry(date: Date(), data: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        completion(WidgetEntry(date: Date(), data: WidgetSharedStore.read() ?? .sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        let entry = WidgetEntry(date: Date(), data: WidgetSharedStore.read() ?? WidgetSharedData())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(60))))
    }
}

extension WidgetSharedData {
    /// The sample the widget shows while it is being added (never real data).
    static var sample: WidgetSharedData {
        WidgetSharedData(
            continueWatching: [
                WidgetContinueWatchingItem(
                    mediaID: 1, title: "Harbor Lights", detail: "S1·E5 · 12m left", progress: 0.62
                ),
                WidgetContinueWatchingItem(
                    mediaID: 2, title: "Quiet Orbit", detail: "Movie · 1h 2m left", progress: 0.31
                ),
            ],
            downloads: [
                WidgetDownloadItem(
                    id: "sample", title: "Harbor Lights · S1·E5", progress: 0.42,
                    speed: "2.4 MB/s", timeLeft: "3 min left", state: "Downloading"
                ),
            ]
        )
    }
}
