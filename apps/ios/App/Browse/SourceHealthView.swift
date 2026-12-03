import MangaData
import SwiftUI

/// How each source the library uses has been doing: its status from recent requests, the last
/// success, what went wrong, and what to do about it (check again, pass a Cloudflare check in
/// the browser, or move its series to another source).
struct SourceHealthView: View {
    @Environment(AppModel.self) private var app
    @State private var counts: [Int64: Int] = [:]
    @State private var series: [Int64: [LibraryManga]] = [:]
    @State private var names: [Int64: String] = [:]
    @State private var webPage: WebPage?
    @State private var webPageSource: Int64?

    private var health: SourceHealthMonitor {
        app.health
    }

    /// Worst first, then by name.
    private var sourceIDs: [Int64] {
        counts.keys.sorted { lhs, rhs in
            let left = health.status(lhs)
            let right = health.status(rhs)
            if left != right {
                return left > right
            }
            return (names[lhs] ?? "").localizedCaseInsensitiveCompare(names[rhs] ?? "") == .orderedAscending
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(sourceIDs, id: \.self) { sourceID in
                    SourceHealthRow(
                        sourceID: sourceID,
                        name: names[sourceID] ?? "Source \(sourceID)",
                        iconURL: app.source(id: sourceID)?.iconURL,
                        record: health.records[sourceID],
                        status: health.status(sourceID),
                        series: counts[sourceID] ?? 0,
                        affected: series[sourceID] ?? [],
                        installed: app.source(id: sourceID) != nil,
                        checking: health.checking.contains(sourceID),
                        actions: actions(for: sourceID)
                    )
                }
            } footer: {
                Text(footer)
            }
            .themedRows()
        }
        .themedBackground()
        .overlay {
            if counts.isEmpty {
                ContentUnavailableView(
                    "No sources in use",
                    systemImage: "stethoscope",
                    description: Text("Sources your library series come from show here.")
                )
            }
        }
        .navigationTitle("Source health")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Check all", systemImage: "arrow.clockwise") {
                    Task { await health.check(app: app) }
                }
                .disabled(!health.checking.isEmpty)
            }
        }
        .webViewSheet(page: $webPage) {
            if let sourceID = webPageSource {
                await health.check(app: app, sourceID: sourceID)
            }
        }
        .task { await load() }
    }

    private var footer: String {
        let checks = health.checksEnabled
            ? "Each source is checked once a day by fetching one of its series' chapter lists."
            : "Daily checks are off (Settings → Library)."
        guard let last = health.lastCheck else { return checks }
        return "\(checks) Last check \(last.formatted(.relative(presentation: .named)))."
    }

    private func actions(for sourceID: Int64) -> SourceHealthRow.Actions {
        SourceHealthRow.Actions(
            check: { Task { await health.check(app: app, sourceID: sourceID) } },
            openWebView: app.source(id: sourceID).flatMap { URL(string: "\($0.baseURL)/") }.map { url in
                {
                    webPageSource = sourceID
                    webPage = WebPage(url: url)
                }
            }
        )
    }

    private func load() async {
        let library = await (try? app.database.library()) ?? []
        series = Dictionary(grouping: library, by: \.manga.source)
            .filter { $0.key != LocalSource.sourceID }
        counts = series.mapValues(\.count)
        for sourceID in counts.keys {
            names[sourceID] = await app.sourceName(id: sourceID)
        }
        await health.refreshLibrarySources(app: app)
    }
}

private struct SourceHealthRow: View {
    struct Actions {
        let check: () -> Void
        /// Nil when the source is not installed.
        let openWebView: (() -> Void)?
    }

    let sourceID: Int64
    let name: String
    let iconURL: URL?
    let record: SourceHealthRecord?
    let status: SourceHealthStatus
    let series: Int
    /// The library series on this source, listed while it is struggling.
    let affected: [LibraryManga]
    let installed: Bool
    let checking: Bool
    let actions: Actions

    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate

    private var lastSuccessText: String {
        guard let date = record?.lastSuccess else { return "No successful request recorded" }
        return "Last success \(date.formatted(.relative(presentation: .named)))"
    }

    private var tint: Color {
        switch status {
        case .unknown: .secondary
        case .healthy: .green
        case .degraded: .yellow
        case .failing, .dead: .red
        case .needsCloudflare: .orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SourceIcon(name: name, url: iconURL, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.medium))
                    Label(status.title, systemImage: status.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                }
                Spacer(minLength: 0)
                if checking {
                    ProgressView()
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(series == 1 ? "1 library series" : "\(series) library series")
                Text(lastSuccessText)
                if let summary = SourceHealthLogic.errorSummary(record), status != .healthy {
                    Text(summary)
                    if let message = record?.lastFailure?.message {
                        Text(message).lineLimit(2)
                    }
                }
                if !installed {
                    Text("The extension is not installed.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            buttons
            if status.dot == .amber || status.dot == .red, !affected.isEmpty {
                SourceHealthAffectedSeries(series: affected)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if installed {
                Button("Check now", systemImage: "arrow.clockwise", action: actions.check)
                    .disabled(checking)
            }
            if let open = actions.openWebView {
                // The user passes the check in the browser; it is never solved for them.
                if status == .needsCloudflare {
                    Button("Needs Cloudflare check", systemImage: "shield.lefthalf.filled", action: open)
                        .tint(.orange)
                } else {
                    Button("WebView", systemImage: "safari", action: open)
                        .tint(palette.primary)
                }
            }
            if status != .healthy, status != .unknown {
                // A NavigationLink would take over the whole row.
                Button("Migrate these", systemImage: "arrow.left.arrow.right") {
                    navigate(.sourceMigration(id: sourceID))
                }
            }
        }
        .font(.caption.weight(.semibold))
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
