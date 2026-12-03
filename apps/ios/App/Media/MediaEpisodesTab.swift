import MediaCore
import SwiftUI

/// The Episodes tab: season chips and the Sub / Dub segment, "28 episodes" with search and display options, then the
/// rows (or a grid of numbered tiles).
struct MediaEpisodesTab: View {
    @Bindable var model: MediaDetailModel
    let play: (PlayerEpisode) -> Void
    let playFromStart: (PlayerEpisode) -> Void
    let chooseSource: (PlayerEpisode) -> Void
    let download: (PlayerEpisode) -> Void
    var switchSeason: (MediaTarget, AnimeSeason, AnimeSeasonList) -> Void = { _, _, _ in }

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var searching = false
    @State private var showingOptions = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        let all = model.decoratedEpisodes
        let rows = model.display.apply(all, query: searching ? model.query : "")
        VStack(alignment: .leading, spacing: 0) {
            AnimeSeasonSection(model: model, switchSeason: switchSeason)
            if !model.seasons.isEmpty {
                seasonChips
            }
            header(count: all.count)
            if searching {
                searchField
            }
            if all.isEmpty {
                if !model.loading, model.media != nil {
                    ContentUnavailableView(
                        "No episodes yet",
                        systemImage: "film",
                        description: Text("Pull to check again.")
                    )
                }
            } else if rows.isEmpty {
                Text("No episodes match")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            } else if model.display.grid {
                grid(rows)
            } else {
                list(rows)
            }
        }
        .sheet(isPresented: $showingOptions) {
            MediaEpisodeOptionsSheet(model: model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .formSheetSizing()
        }
    }

    private var seasonChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.seasons, id: \.self) { season in
                    let selected = season == (model.season ?? model.seasons.first)
                    Button {
                        Haptics.play(.selection)
                        Motion.animate(.snappy(duration: 0.25)) { model.season = season }
                    } label: {
                        Text("Season \(MediaTimeText.number(season))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? palette.onPrimary : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background {
                                if selected {
                                    Capsule().fill(palette.primary)
                                } else {
                                    Capsule().fill(.primary.opacity(0.07))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 14)
        .onAppear { model.season = model.season ?? model.seasons.first }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 6) {
            Text("\(count) episode\(count == 1 ? "" : "s")")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if model.loading {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button {
                Motion.animate {
                    searching.toggle()
                    if !searching {
                        model.query = ""
                    }
                }
                searchFocused = searching
            } label: {
                Image(systemName: searching ? "xmark" : "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(searching ? "Close search" : "Search episodes")
            Button {
                showingOptions = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Display options")
        }
        .buttonStyle(.plain)
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Episode number or title", text: $model.query)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(.primary.opacity(0.07), in: Capsule())
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func list(_ rows: [ShowEpisode]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                MediaSwipeRow(
                    leading: watchedSwipe(row.episode),
                    trailing: downloadSwipe(row.episode),
                    onTap: { play(row.episode) },
                    content: {
                        MediaEpisodeRow(
                            row: row,
                            fallbackArt: model.anilist?.banner ?? model.media?.backgroundURL ?? model.posterURL,
                            showAirDate: model.display.showAirDates,
                            showRating: model.display.showRatings,
                            download: { download(row.episode) }
                        )
                    }
                )
                .contextMenu { menu(row.episode) }
            }
        }
    }

    private func grid(_ rows: [ShowEpisode]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
            ForEach(rows) { row in
                MediaEpisodeTile(row: row)
                    .onTapGesture { play(row.episode) }
                    .onLongPressGesture {
                        Haptics.play(.press)
                        chooseSource(row.episode)
                    }
                    .accessibilityAction(named: "Choose source") { chooseSource(row.episode) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    /// Download, or delete a finished download.
    private func downloadSwipe(_ episode: PlayerEpisode) -> MediaSwipeAction {
        let center = MediaDownloadCenter.shared
        if let item = center.item(episodeID: episode.id), item.phase == .downloaded {
            return MediaSwipeAction(title: "Delete", systemImage: "trash", tint: .red) { center.delete(item.id) }
        }
        return MediaSwipeAction(title: "Download", systemImage: "arrow.down.circle", tint: .gray) {
            download(episode)
        }
    }

    private func watchedSwipe(_ episode: PlayerEpisode) -> MediaSwipeAction {
        MediaSwipeAction(
            title: episode.seen ? "Unwatched" : "Watched",
            systemImage: episode.seen ? "eye.slash" : "checkmark.circle",
            tint: episode.seen ? .gray : palette.primary
        ) {
            Task { await model.setSeen([episode.id], !episode.seen, database: app.database) }
        }
    }

    @ViewBuilder
    private func menu(_ episode: PlayerEpisode) -> some View {
        Button("Play", systemImage: "play.fill") { play(episode) }
        if episode.positionMs > 0 {
            Button("Play from the start", systemImage: "backward.end.fill") { playFromStart(episode) }
        }
        Button("Choose source…", systemImage: "server.rack") { chooseSource(episode) }
        Divider()
        Button(episode.seen ? "Mark unwatched" : "Mark watched", systemImage: episode.seen ? "eye.slash" : "eye") {
            Task { await model.setSeen([episode.id], !episode.seen, database: app.database) }
        }
        Button("Mark previous as watched", systemImage: "text.badge.checkmark") {
            Task { await model.markPreviousSeen(before: episode, database: app.database) }
        }
    }
}

/// Sort, layout, which extras show and which rows hide. Changes save for this title at once; "Use for all titles"
/// makes them the default.
struct MediaEpisodeOptionsSheet: View {
    @Bindable var model: MediaDetailModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort") {
                    Picker("Sort", selection: binding(\.descending)) {
                        Text("Oldest first").tag(false)
                        Text("Newest first").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section("Layout") {
                    Picker("Layout", selection: binding(\.grid)) {
                        Text("List").tag(false)
                        Text("Grid").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section("Show") {
                    Toggle("Air dates", isOn: binding(\.showAirDates))
                    Toggle("Episode ratings", isOn: binding(\.showRatings))
                }
                Section {
                    Toggle("Hide watched", isOn: binding(\.hideWatched))
                    Toggle("Hide filler", isOn: binding(\.hideFiller))
                } header: {
                    Text("Filter")
                } footer: {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.displayIsOwn
                            ? "These options are saved for this title."
                            : "This title follows your default options.")
                        if model.displayIsOwn {
                            Button("Use for all titles") {
                                Haptics.play(.success)
                                model.useDisplayForAll()
                            }
                            .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
            .navigationTitle("Display options")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func binding(_ keyPath: WritableKeyPath<EpisodeDisplay, Bool>) -> Binding<Bool> {
        Binding {
            model.display[keyPath: keyPath]
        } set: { value in
            var display = model.display
            display[keyPath: keyPath] = value
            Motion.animate { model.setDisplay(display) }
        }
    }
}
