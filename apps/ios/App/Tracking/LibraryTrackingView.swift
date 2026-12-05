import MediaCore
import SwiftUI

/// "Track your library": pick a tracker, then confirm the match found for each library series
/// without an entry there, or pick another. Opened from Settings → Tracking, the library's
/// update menu, and offered after logging in to a tracker.
struct LibraryTrackingView: View {
    let initialTracker: TrackerID?

    @Environment(AppModel.self) private var app
    @State private var picking: LibraryTrackingSeries?
    @State private var confirmingAll = false
    @State private var showingTracked = false
    @State private var loggingIn = false
    @State private var scope: LibraryTrackingScope = .manga

    private var store: LibraryTrackingStore {
        app.libraryTracking
    }

    var body: some View {
        @Bindable var store = store
        List {
            if MediaModeStore.shared.featureEnabled {
                Section {
                    Picker("Scope", selection: $scope) {
                        ForEach(LibraryTrackingScope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("library-tracking-scope")
                }
                .themedRows()
            }
            if scope == .anime {
                AnimeListImportSections()
            } else if scope == .tv {
                TVListImportSections()
            } else {
                mangaSections
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Track your library")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .task { await store.open(tracker: initialTracker, app: app) }
        .sheet(item: $picking) { series in
            LibraryMatchPickerSheet(series: series).formSheetSizing()
        }
        .sheet(isPresented: $loggingIn) {
            NavigationStack {
                TrackingSettingsView(showsLibraryTracking: false)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { loggingIn = false }
                        }
                    }
            }
        }
        .onChange(of: loggingIn) { _, open in
            if !open {
                Task { await store.open(tracker: nil, app: app) }
            }
        }
        .confirmationDialog(
            confirmTitle,
            isPresented: $confirmingAll,
            titleVisibility: .visible
        ) {
            Button("Link \(store.strongMatches.count) series") { store.confirmAllStrong() }
        } message: {
            Text("Each series is linked to its best match (\(TitleSimilarity.strongThreshold) % or more), "
                + "as adding tracking by hand does. Progress read here is sent when it's ahead.")
        }
    }

    @ViewBuilder
    private var mangaSections: some View {
        if let error = store.error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .onTapGesture { store.error = nil }
            }
            .themedRows()
        }
        if let tracker = store.tracker {
            headerSection(tracker)
            needsTrackerSection(tracker)
            trackedSection(tracker)
        } else {
            noTrackerSection
        }
    }

    private var confirmTitle: String {
        "Link \(store.strongMatches.count) strong matches to \(store.tracker?.name ?? "the tracker")?"
    }

    // MARK: Sections

    private var noTrackerSection: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "link.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                Text("Log in to a tracker").font(.headline)
                Text("Then every series in your library can be matched to its entry there in a few taps.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Log in") { loggingIn = true }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
        .themedRows()
    }

    private func headerSection(_ tracker: TrackerID) -> some View {
        Section {
            TrackerChooser(selected: tracker, trackers: store.trackers) { next in
                Task { await store.select(next) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(summary)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("library-tracking-summary")
                searchStatus(tracker)
            }
            .padding(.vertical, 2)
        }
        .themedRows()
    }

    private var summary: String {
        let total = store.series.count
        let tracked = store.trackedSeries.count
        var parts = ["\(total) series", "\(tracked) tracked", "\(total - tracked) to check"]
        if store.skippedCount > 0 {
            parts.append("\(store.skippedCount) skipped")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func searchStatus(_ tracker: TrackerID) -> some View {
        let rows = store.untrackedSeries
        let done = rows.count(where: { row in
            switch store.states[row.id] {
            case .matched, .failed: true
            default: false
            }
        })
        if let bulk = store.bulkProgress {
            HStack {
                ProgressView(value: Double(bulk.done), total: Double(max(bulk.total, 1)))
                Text("Linking \(bulk.done) of \(bulk.total)").font(.caption).foregroundStyle(.secondary)
                Button("Stop") { store.cancelBulk() }.font(.caption).buttonStyle(.borderless)
            }
        } else if store.isSearching {
            HStack {
                ProgressView(value: Double(done), total: Double(max(rows.count, 1)))
                Text("Searching \(tracker.name) · \(done) of \(rows.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("Pause") { store.stopSearching() }.font(.caption).buttonStyle(.borderless)
            }
        } else if done < rows.count {
            Button("Resume searching", systemImage: "play.fill") { store.startSearching() }
                .font(.caption)
                .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private func needsTrackerSection(_ tracker: TrackerID) -> some View {
        @Bindable var store = store
        let rows = store.untrackedSeries
        let strong = store.strongMatches.count
        Section {
            if strong > 0 {
                Button {
                    confirmingAll = true
                } label: {
                    Label("Confirm all strong matches (\(strong))", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(store.bulkProgress != nil)
                .accessibilityIdentifier("library-tracking-confirm-all")
            }
            if rows.isEmpty {
                Label("Every series is tracked on \(tracker.name).", systemImage: "checkmark.seal")
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { series in
                NeedsTrackerRow(
                    series: series,
                    state: store.states[series.id] ?? .queued,
                    isSkipped: store.skipped.contains(series.id),
                    isBusy: store.busy.contains(series.id),
                    confirm: { media in Task { await store.confirm(media, mangaID: series.id) } },
                    otherResults: { picking = series },
                    skip: { store.setSkipped(!store.skipped.contains(series.id), mangaID: series.id) },
                    retry: { store.startSearching() }
                )
            }
        } header: {
            Text("Needs a tracker (\(rows.count))")
        } footer: {
            if store.skippedCount > 0 || store.showSkipped {
                Toggle("Show skipped (\(store.skippedCount))", isOn: $store.showSkipped)
                    .font(.footnote)
                    .padding(.top, 6)
            }
        }
        .themedRows()
    }

    private func trackedSection(_ tracker: TrackerID) -> some View {
        let rows = store.trackedSeries
        return Section {
            DisclosureGroup(isExpanded: $showingTracked) {
                ForEach(rows) { series in
                    TrackedRow(series: series, tracker: tracker, isBusy: store.busy.contains(series.id)) {
                        picking = series
                    } unlink: {
                        Task { await store.unlink(mangaID: series.id) }
                    }
                }
            } label: {
                Text("Already tracked (\(rows.count))").font(.subheadline.weight(.semibold))
            }
        }
        .themedRows()
    }
}

extension TrackingManager {
    /// Trackers "Track your library" can use: available and logged in.
    var loggedInLibraryTrackers: [TrackerID] {
        TrackerID.mangaTrackers.filter { $0.isAvailable && isLoggedIn($0) }
    }
}

/// The logged-in trackers as logo chips; the selected one is filled.
private struct TrackerChooser: View {
    let selected: TrackerID
    let trackers: [TrackerID]
    let choose: (TrackerID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(trackers.isEmpty ? [selected] : trackers) { tracker in
                    Button {
                        choose(tracker)
                    } label: {
                        HStack(spacing: 6) {
                            TrackerLogo(tracker: tracker, size: 22)
                            Text(tracker.name).font(.subheadline.weight(.semibold))
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(
                            Capsule().fill(tracker == selected ? Color.accentColor.opacity(0.18) : Color.secondary
                                .opacity(0.1))
                        )
                        .overlay(Capsule().strokeBorder(tracker == selected ? Color.accentColor : .clear))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tracker == selected ? .isSelected : [])
                }
            }
        }
    }
}
