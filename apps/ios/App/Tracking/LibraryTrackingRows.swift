import MediaCore
import SwiftUI

/// A library series without an entry on the tracker: our cover and title, then the best match
/// found (or the search's state), with Confirm, Other results and Skip.
struct NeedsTrackerRow: View {
    let series: LibraryTrackingSeries
    let state: LibraryTrackingStore.RowState
    let isSkipped: Bool
    let isBusy: Bool
    let confirm: (TrackerMedia) -> Void
    let otherResults: () -> Void
    let skip: () -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CoverImage(url: series.cover, cornerRadius: 4).frame(width: 36)
                Text(series.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if isSkipped {
                    Text("Skipped").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(.vertical, 4)
        .opacity(isSkipped ? 0.6 : 1)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .queued:
            Text("Waiting to search…").font(.caption).foregroundStyle(.secondary)
            actions(best: nil)
        case .searching:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Searching…").font(.caption).foregroundStyle(.secondary)
            }
        case let .matched(match):
            if let best = match.best {
                MatchCard(match: best)
            } else {
                Text("No match found").font(.caption).foregroundStyle(.secondary)
            }
            actions(best: match.best)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
            HStack {
                Button("Try again", action: retry)
                Spacer()
                Button("Search…", action: otherResults)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderless)
        }
    }

    private func actions(best: ScoredMedia?) -> some View {
        HStack(spacing: 14) {
            if let best {
                Button {
                    confirm(best.media)
                } label: {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Confirm")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isBusy)
            }
            Button(best == nil ? "Search…" : "Other results", action: otherResults)
                .buttonStyle(.borderless)
            Spacer()
            Button(isSkipped ? "Unskip" : "Skip", action: skip)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.semibold))
    }
}

/// A tracker entry: cover, title, year · format · status · chapters, and the match score.
struct MatchCard: View {
    let match: ScoredMedia

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CoverImage(url: match.media.cover, cornerRadius: 4).frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(match.media.title).font(.subheadline).lineLimit(2)
                Text(Self.details(match.media))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            ScoreChip(score: match.score)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }

    static func details(_ media: TrackerMedia) -> String {
        var parts: [String] = []
        if let year = media.year {
            parts.append(String(year))
        }
        parts += [media.format, media.status].compactMap(\.self)
        if let chapters = media.chapters {
            parts.append("\(chapters) ch")
        }
        return parts.joined(separator: " · ")
    }
}

/// The match score as a "92 %" chip: green when strong, orange when close, grey otherwise.
struct ScoreChip: View {
    let score: Int

    var body: some View {
        Text("\(score) %")
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.15)))
            .accessibilityLabel("\(score) percent match")
    }

    private var color: Color {
        if score >= TitleSimilarity.strongThreshold {
            return .green
        }
        return score >= 70 ? .orange : .secondary
    }
}

/// A series already linked on the tracker; tap to change the entry, swipe to unlink.
struct TrackedRow: View {
    let series: LibraryTrackingSeries
    let tracker: TrackerID
    let isBusy: Bool
    let change: () -> Void
    let unlink: () -> Void

    var body: some View {
        Button(action: change) {
            HStack(spacing: 10) {
                CoverImage(url: series.cover, cornerRadius: 4).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(series.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    Label(series.tracks[tracker]?.title ?? "", systemImage: "link")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isBusy {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .swipeActions {
            Button("Unlink", role: .destructive, action: unlink)
        }
        .contextMenu {
            Button("Change entry", systemImage: "arrow.triangle.2.circlepath", action: change)
            Button("Unlink", systemImage: "link.badge.minus", role: .destructive, action: unlink)
        }
    }
}

/// "Other results": the top results for a series and a search field, to pick its entry by hand.
struct LibraryMatchPickerSheet: View {
    let series: LibraryTrackingSeries

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [ScoredMedia] = []
    @State private var loading = false
    @State private var error: String?

    private var store: LibraryTrackingStore {
        app.libraryTracking
    }

    var body: some View {
        NavigationStack {
            List {
                if let tracker = store.tracker, let linked = series.tracks[tracker] {
                    Section("Linked") {
                        Label(linked.title, systemImage: "link")
                        Button("Unlink", role: .destructive) {
                            Task { await store.unlink(mangaID: series.id) }
                            dismiss()
                        }
                    }
                }
                Section {
                    ForEach(results) { result in
                        Button {
                            Task { await store.confirm(result.media, mangaID: series.id) }
                            dismiss()
                        } label: {
                            MatchCard(match: result).foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text(series.title).lineLimit(1)
                }
            }
            .overlay {
                if loading {
                    ProgressView()
                } else if let error {
                    Text(error).foregroundStyle(.secondary).padding()
                } else if results.isEmpty {
                    Text("No results").foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onSubmit(of: .search) { Task { await search() } }
            .navigationTitle("Other results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                query = series.title
                if let cached = store.match(for: series.id), !cached.results.isEmpty {
                    results = cached.results
                } else {
                    await search()
                }
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            results = try await store.manualSearch(text, for: series).results
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
