import SwiftUI

/// The airing schedule: a week strip (yesterday + 6 days), All · My library, and the day's episodes grouped into
/// Morning, Afternoon and Evening, with countdowns, LIVE, Tracked / In library and Remind me. Today opens at the
/// first live or upcoming episode.
struct ScheduleView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var days = ScheduleModel.week(today: Date())
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var entries: [Date: Loadable<[AiringEntry]>] = [:]
    @State private var links = LibraryLinks()
    @Bindable private var preferences = DiscoverPreferences.shared

    var body: some View {
        ScrollViewReader { proxy in
            List {
                content(proxy: proxy)
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
        }
        .safeAreaInset(edge: .top, spacing: 0) { bar }
        .themedBackground()
        .navigationTitle("Schedule")
        .navigationBarTitleDisplayMode(.inline)
        .catalogOpener()
        .task { links = await CatalogLibrary(app: app).links() }
        .task(id: selected) { await load(selected, force: false) }
        .refreshable { await load(selected, force: true) }
        .accessibilityIdentifier("schedule")
    }

    private var bar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    dayButton(day)
                }
            }
            Picker("Show", selection: $preferences.scheduleLibraryOnly) {
                Text("All").tag(false)
                Text("My library").tag(true)
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .background(.bar)
    }

    private func dayButton(_ day: Date) -> some View {
        let calendar = Calendar.current
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: selected)
        return Button {
            selected = day
            Haptics.play(.selection)
        } label: {
            VStack(spacing: 6) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isToday ? palette.primary : .secondary)
                Text(day.formatted(.dateTime.day()))
                    .font(.title3.weight(isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? palette.onPrimary : .primary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(isSelected ? palette.primary : .clear))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var placeholders: some View {
        Section {
            ForEach(0 ..< 5, id: \.self) { _ in
                HStack(spacing: 12) {
                    SkeletonShape(cornerRadius: 4).frame(width: 56, height: 12)
                    SkeletonShape(cornerRadius: 6).frame(width: 40, height: 60)
                    SkeletonShape(cornerRadius: 4).frame(height: 14)
                }
            }
        }
        .themedRows()
    }

    @ViewBuilder
    private func content(proxy: ScrollViewProxy) -> some View {
        switch entries[selected] ?? .loading {
        case .loading:
            placeholders
        case let .failed(message):
            Section {
                RowFailedLine(title: "the schedule") { Task { await load(selected, force: true) } }
                    .listRowInsets(EdgeInsets())
                    .help(message)
            }
            .themedRows()
        case let .ready(list):
            let groups = ScheduleModel.group(
                list,
                libraryOnly: preferences.scheduleLibraryOnly,
                library: Set(links.inLibrary.keys)
            )
            if groups.isEmpty {
                ContentUnavailableView(
                    preferences.scheduleLibraryOnly ? "None of your titles air this day" : "Nothing airs this day",
                    systemImage: "calendar"
                )
                .listRowBackground(Color.clear)
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ForEach(groups, id: \.part) { group in
                    Section(group.part.title) {
                        ForEach(group.entries) { entry in
                            ScheduleRow(entry: entry, now: context.date, links: links)
                                .id(entry.id)
                        }
                    }
                    .themedRows()
                }
            }
            .onAppear {
                guard Calendar.current.isDateInToday(selected),
                      let first = ScheduleModel.firstUpcoming(groups, now: Date()) else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
        }
    }

    private func load(_ day: Date, force: Bool) async {
        if !force, entries[day]?.value != nil {
            return
        }
        entries[day] = .loading
        let (from, to) = ScheduleModel.bounds(day)
        let adult = preferences.adult
        do {
            let list = try await AniListCatalogClient.shared.schedule(from: from, to: to)
            entries[day] = .ready(list.filter { adult || !$0.media.isAdult })
        } catch is CancellationError {
            entries[day] = nil
        } catch {
            entries[day] = .failed(error.localizedDescription)
        }
    }
}

/// One episode: time, poster, title, "Episode 9" and its status, the library capsule and the bell.
private struct ScheduleRow: View {
    let entry: AiringEntry
    let now: Date
    let links: LibraryLinks

    @Environment(AppModel.self) private var app
    @Environment(\.catalogActions) private var actions
    @Environment(\.palette) private var palette
    @State private var reminded = false

    var body: some View {
        let status = ScheduleModel.status(entry.airingAt, now: now)
        HStack(spacing: 12) {
            Text(entry.airingAt.formatted(date: .omitted, time: .shortened))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(status == .aired ? .secondary : .primary)
                .frame(width: 68, alignment: .leading)
            Button {
                actions.open(entry.media)
            } label: {
                HStack(spacing: 12) {
                    MediaPoster(title: entry.media.title, coverURL: entry.media.cover, cornerRadius: 6)
                        .frame(width: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.media.title).font(.body).lineLimit(2)
                        HStack(spacing: 6) {
                            Text("Episode \(entry.episode)").foregroundStyle(.secondary)
                            switch status {
                            case .upcoming:
                                Text(ScheduleModel.countdown(entry.airingAt, now: now) ?? "")
                                    .foregroundStyle(palette.primary)
                            case .live:
                                TagCapsule(text: "LIVE", tint: .red, filled: true)
                            case .aired:
                                EmptyView()
                            }
                        }
                        .font(.footnote)
                        if links.tracked.contains(entry.media.id) {
                            TagCapsule(text: "Tracked", tint: .green)
                        } else if links.inLibrary[entry.media.id] != nil {
                            TagCapsule(text: "In library", tint: palette.primary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Info", systemImage: "info.circle") { actions.info(entry.media) }
            }
            if status == .upcoming {
                Button {
                    Task { await toggleReminder() }
                } label: {
                    Image(systemName: reminded ? "bell.fill" : "bell")
                        .font(.body)
                        .foregroundStyle(reminded ? palette.primary : .secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(reminded ? "Reminder on. Tap to cancel." : "Remind me")
            }
        }
        .onAppear { reminded = EpisodeReminder.isOn(entry) }
    }

    private func toggleReminder() async {
        switch await EpisodeReminder.toggle(entry) {
        case .on:
            reminded = true
            Haptics.play(.success)
        case .off:
            reminded = false
            Haptics.play(.toggle)
        case .notificationsOff:
            app.mediaTracking.toasts.show(
                "Notifications are off for \(Brand.name). Turn them on in Settings to get reminders.",
                style: .failure
            )
        }
    }
}
