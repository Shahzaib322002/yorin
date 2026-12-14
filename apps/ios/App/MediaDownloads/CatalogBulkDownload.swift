import Foundation
import MangaData
import MediaCore
import Observation
import SwiftUI

/// Catalog bulk download: turns selected Stremio catalog tiles — from any add-on — into queued downloads.
///
/// Each preview is resolved the same way opening its page does: the meta add-ons describe it
/// (`StremioHub.meta`), the title and its episodes are written to the media tables (`StremioEntryStore`),
/// and every episode not already queued or downloaded becomes a download item. Items are keyed by type/id,
/// never by add-on, so other add-ons' catalogs work exactly like ours. A title no meta add-on can describe
/// is reported in the plan instead of failing the batch.
///
/// Nothing is queued until the user confirms the plan: how many downloads, how many were already on the
/// device, what couldn't be resolved, the source rule for the batch, and the free space.
@MainActor
@Observable
final class CatalogBulkDownloader {
    /// A title that produced no downloads, and why.
    struct Failure: Identifiable {
        var title: String
        var reason: String
        var id: String { title + "\n" + reason }
    }

    /// What confirming will queue.
    struct Plan {
        var items: [MediaDownloadItem] = []
        /// Episodes found across the resolved titles (queued + already have).
        var episodes = 0
        /// Episodes skipped because they are already queued, downloading or downloaded.
        var alreadyHave = 0
        var failures: [Failure] = []
        var batchTitle: String

        /// Titles contributing at least one download.
        var titles: Int {
            Set(items.map(\.mediaID)).count
        }
    }

    enum Phase: Equatable {
        case idle
        case resolving(done: Int, total: Int)
        case confirming
        case queued(Int)
    }

    private(set) var phase: Phase = .idle
    private(set) var plan: Plan?
    /// The batch's source rule, picked in the confirmation sheet.
    var rule: DownloadSourceRule = .debridFirst
    /// Quality for the whole batch as a height; 0 is "Best available". Starts from Settings → Downloads quality.
    var quality: Int = MediaDownloadSettings.shared.quality ?? 0

    static let qualityChoices: [(height: Int, title: String)] = [
        (0, "Best available"), (2160, "2160p (4K)"), (1080, "1080p"),
        (720, "720p"), (480, "480p"), (360, "360p"),
    ]

    private var task: Task<Void, Never>?
    /// Bumped on every start/cancel so a superseded resolve can't resurrect its plan.
    private var generation = 0

    func start(previews: [StremioMetaPreview], batchTitle: String, app: AppModel) {
        generation += 1
        let gen = generation
        task?.cancel()
        plan = nil
        phase = .resolving(done: 0, total: previews.count)
        task = Task { await resolve(previews: previews, batchTitle: batchTitle, app: app, generation: gen) }
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        plan = nil
        phase = .idle
    }

    /// Queues the confirmed plan as one batch.
    func confirm() {
        guard let plan, !plan.items.isEmpty else { return }
        let batchID = UUID().uuidString
        let items = plan.items.map { item in
            var item = item
            item.batchID = batchID
            item.batchTitle = plan.batchTitle
            item.sourceRule = rule.rawValue
            item.qualityOverride = quality
            return item
        }
        MediaDownloadCenter.shared.downloadBatch(items)
        Haptics.play(.success)
        phase = .queued(items.count)
    }

    /// Free space for the confirmation sheet; nil when the volume won't say.
    static var freeBytes: Int64? {
        let root = MediaDownloadCenter.defaultRoot
        return try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    private func resolve(
        previews: [StremioMetaPreview],
        batchTitle: String,
        app: AppModel,
        generation gen: Int
    ) async {
        // Metas are the slow part (an add-on round trip each): fetch four at a time. Storing records and
        // classifying episodes afterwards is quick and stays in catalog order.
        var metas: [StremioMeta?] = Array(repeating: nil, count: previews.count)
        var done = 0
        await withTaskGroup(of: (Int, StremioMeta?).self) { group in
            var next = 0
            func addNext() {
                guard next < previews.count else { return }
                let index = next
                next += 1
                let preview = previews[index]
                group.addTask {
                    (index, await app.media.stremio.meta(type: preview.type, id: preview.id))
                }
            }
            for _ in 0..<min(4, previews.count) {
                addNext()
            }
            for await (index, meta) in group {
                metas[index] = meta
                done += 1
                if gen == generation {
                    phase = .resolving(done: done, total: previews.count)
                }
                addNext()
            }
        }
        guard gen == generation else { return }

        var plan = Plan(batchTitle: batchTitle)
        let center = MediaDownloadCenter.shared
        for (preview, meta) in zip(previews, metas) {
            guard gen == generation else { return }
            guard let meta else {
                plan.failures.append(
                    Failure(title: preview.name, reason: "No add-on could describe this title")
                )
                continue
            }
            do {
                let result = try await StremioEntryStore.store(
                    meta,
                    target: TVDiscoverModel.target(preview),
                    database: app.database
                )
                guard let mediaID = result.media.id else {
                    plan.failures.append(Failure(title: preview.name, reason: "Couldn't save this title"))
                    continue
                }
                let records = try await app.database.episodes(mediaID: mediaID)
                if records.isEmpty {
                    plan.failures.append(Failure(title: preview.name, reason: "No episodes to download"))
                    continue
                }
                let episodes = Dictionary(
                    MediaPlaybackBuilder.playerEpisodes(records).map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                for record in records {
                    guard let recordID = record.id, let episode = episodes[recordID] else { continue }
                    plan.episodes += 1
                    let existing = center.item(episodeID: recordID)?.phase
                    if existing != nil, existing != .failed {
                        plan.alreadyHave += 1
                        continue
                    }
                    if let item = MediaDownloadItem(
                        media: result.media,
                        episode: episode,
                        url: record.url,
                        category: nil,
                        asMovie: meta.isMovie
                    ) {
                        plan.items.append(item)
                    }
                }
            } catch {
                plan.failures.append(Failure(title: preview.name, reason: error.localizedDescription))
            }
        }
        guard gen == generation else { return }
        self.plan = plan
        phase = .confirming
    }
}

/// The bulk download sheet: resolving progress, then the plan to confirm, then the queued count.
struct CatalogBulkDownloadSheet: View {
    @Bindable var downloader: CatalogBulkDownloader
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .themedBackground()
                .navigationTitle("Bulk download")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            downloader.cancel()
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
    }

    @ViewBuilder
    private var content: some View {
        switch downloader.phase {
        case .idle:
            Color.clear
        case let .resolving(done, total):
            VStack(spacing: 14) {
                ProgressView(value: Double(done), total: Double(max(1, total)))
                    .frame(maxWidth: 260)
                Text("Checking titles… \(done) of \(total)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text("Looking up episodes and what's already on this device. Nothing is queued yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        case .confirming:
            if let plan = downloader.plan {
                confirmation(plan)
            }
        case let .queued(count):
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                Text("Queued \(count) download\(count == 1 ? "" : "s")")
                    .font(.headline)
                Text("They download in order. Progress, failures and retry live on the batch card "
                    + "in Video downloads.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Done") { dismiss() }
                    .font(.headline)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    @ViewBuilder
    private func confirmation(_ plan: CatalogBulkDownloader.Plan) -> some View {
        Form {
            Section {
                LabeledContent("Downloads to queue", value: "\(plan.items.count)")
                if plan.titles > 1 {
                    LabeledContent("Titles", value: "\(plan.titles)")
                }
                if plan.alreadyHave > 0 {
                    LabeledContent("Already queued or downloaded", value: "\(plan.alreadyHave)")
                }
                if let free = CatalogBulkDownloader.freeBytes {
                    LabeledContent("Free space", value: formattedSize(free))
                }
            } header: {
                Text(plan.batchTitle)
            } footer: {
                if let free = CatalogBulkDownloader.freeBytes, free < 1_000_000_000, !plan.items.isEmpty {
                    Text("Free space is low. Downloads that run out of space fail and can be retried "
                        + "from the batch card.")
                } else if plan.items.isEmpty {
                    Text("Nothing new to download.")
                } else {
                    Text("Series and packs queue every episode in order. Already-downloaded episodes "
                        + "are skipped.")
                }
            }
            .themedRows()

            if !plan.items.isEmpty {
                Section {
                    Picker("Source", selection: $downloader.rule) {
                        ForEach(DownloadSourceRule.allCases, id: \.self) { rule in
                            Text(rule.title).tag(rule)
                        }
                    }
                } footer: {
                    Text(downloader.rule.detail)
                }
                .themedRows()

                Section {
                    Picker("Quality", selection: $downloader.quality) {
                        ForEach(CatalogBulkDownloader.qualityChoices, id: \.height) { choice in
                            Text(choice.title).tag(choice.height)
                        }
                    }
                } footer: {
                    Text("Each title downloads the stream closest to this quality; "
                        + "titles without that exact quality use the nearest available.")
                }
                .themedRows()

                Section {
                    Button {
                        downloader.confirm()
                    } label: {
                        Text("Queue \(plan.items.count) download\(plan.items.count == 1 ? "" : "s")")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                }
                .themedRows()
            }

            if !plan.failures.isEmpty {
                Section {
                    ForEach(plan.failures.prefix(20)) { failure in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(failure.title).font(.subheadline).lineLimit(1)
                            Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if plan.failures.count > 20 {
                        Text("…and \(plan.failures.count - 20) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Couldn't resolve (\(plan.failures.count))")
                }
                .themedRows()
            }
        }
    }
}
