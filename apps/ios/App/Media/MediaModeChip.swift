import MangaData
import SwiftUI

/// The glass mode chip: the current mode's icon and name; its menu switches between Manga, Anime and Movies & TV
/// (with library counts) and opens "Manage modes…".
struct MediaModeChip: View {
    @Environment(AppModel.self) private var app
    @Bindable private var store = MediaModeStore.shared
    @State private var managing = false

    var body: some View {
        Menu {
            Section {
                ForEach(store.visibleModes) { mode in
                    Button {
                        MediaModeSwitch.select(mode)
                    } label: {
                        Label {
                            Text(mode.title)
                            if let count = store.countLabel(mode) {
                                Text(count)
                            }
                        } icon: {
                            Image(systemName: store.mode == mode ? "checkmark" : mode.systemImage)
                        }
                    }
                }
            }
            Button("Manage modes…", systemImage: "slider.horizontal.3") { managing = true }
        } label: {
            label
        }
        .menuOrder(.fixed)
        .tint(.primary)
        .accessibilityLabel("Mode, \(store.mode.title)")
        .accessibilityHint("Switches between the sections that are turned on")
        .task(id: store.libraryVersion) { await refreshCounts() }
        .sheet(isPresented: $managing) {
            NavigationStack { ManageModesView() }
                .presentationDetents([.medium, .large])
                .formSheetSizing()
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: store.mode.systemImage)
                .foregroundStyle(store.mode.textTint)
                .contentTransition(.symbolEffect(.replace))
            Text(store.mode.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .contentTransition(.interpolate)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .fixedSize()
        .modifier(ChipGlass())
        .animation(.snappy(duration: 0.25), value: store.mode)
    }

    private func refreshCounts() async {
        let database = app.database
        async let manga = await (try? database.library().count) ?? 0
        async let anime = await (try? database.mediaLibrary(kinds: MediaMode.anime.kinds).count) ?? 0
        async let movies = await (try? database.mediaLibrary(kinds: MediaMode.moviesTV.kinds).count) ?? 0
        async let novels = await (try? database.novelLibrary().count) ?? 0
        store.library = await [.manga: manga, .anime: anime, .moviesTV: movies, .novels: novels]
    }
}

/// Switching modes from anywhere: haptic and a crossfade.
@MainActor
enum MediaModeSwitch {
    static func select(_ mode: MediaMode) {
        Motion.animate(.easeInOut(duration: 0.25)) {
            if MediaModeStore.shared.select(mode) {
                Haptics.play(.selection)
            }
        }
    }
}

/// Settings › Modes: one switch per mode. Off hides a mode everywhere; what was added stays. One mode stays on.
struct ManageModesView: View {
    /// In Settings, the per-mode settings follow; in the chip's sheet there is no Settings stack to open them in.
    var showsSettings = false
    @Bindable private var store = MediaModeStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let flags = store.modeFlags
        List {
            Section {
                ForEach(MediaMode.allCases) { mode in
                    Toggle(isOn: Binding {
                        flags.isOn(mode)
                    } set: { on in
                        if store.setOn(mode, on) {
                            Haptics.play(.selection)
                        }
                    }) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.title)
                                Text(flags.isOn(mode) ? (store.countLabel(mode) ?? "On") : "Off")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            SettingsIcon(systemImage: mode.systemImage, color: mode.tint)
                        }
                    }
                    .disabled(!flags.canTurnOff(mode))
                    .accessibilityIdentifier("modes.\(mode.rawValue)")
                }
            } footer: {
                Text(
                    "Off hides a mode everywhere: the mode switch, Library, Recents, Browse and Search. "
                        + "What you added stays, and comes back when you turn it on. One mode always stays on."
                )
            }
            .themedRows()
            if showsSettings {
                Section {
                    if flags.isOn(.manga) {
                        NavigationLink(value: SettingsView.Section.reader) {
                            SettingsLabel(
                                "Manga",
                                subtitle: "Reader, downloads, sources",
                                systemImage: MediaMode.manga.systemImage,
                                color: MediaMode.manga.tint
                            )
                        }
                    }
                    if flags.isOn(.anime) || flags.isOn(.moviesTV) {
                        NavigationLink(value: SettingsView.Page.watching) {
                            SettingsLabel(
                                "Anime, Movies & TV",
                                subtitle: "Player, subtitles, sources, servers",
                                systemImage: "play.rectangle.fill",
                                color: .pink
                            )
                        }
                        .accessibilityIdentifier("settings.watching.row")
                    }
                    if flags.isOn(.novels) {
                        NavigationLink(value: SettingsView.Page.bookSources) {
                            SettingsLabel(
                                "Books",
                                subtitle: "Book sources, OPDS",
                                systemImage: MediaMode.novels.systemImage,
                                color: MediaMode.novels.tint
                            )
                        }
                    }
                } header: {
                    Text("Settings")
                } footer: {
                    Text("Each section shows while its mode is on.")
                }
                .themedRows()
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Modes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !showsSettings {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

extension View {
    /// Adds the mode chip to the leading toolbar slot while the media feature is on; nothing otherwise.
    func mediaModeToolbar(enabled: Bool = true) -> some View {
        modifier(MediaModeToolbar(enabled: enabled))
    }
}

private struct MediaModeToolbar: ViewModifier {
    let enabled: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var store = MediaModeStore.shared

    func body(content: Content) -> some View {
        // The iPad sidebar has the segment instead.
        if enabled, store.chipEnabled, !AdaptiveLayout.isPadRegular(sizeClass) {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    MediaModeChip()
                }
            }
        } else {
            content
        }
    }
}

/// The iPad sidebar's mode segment.
struct MediaModeSegment: View {
    @Bindable private var store = MediaModeStore.shared

    var body: some View {
        Picker("Mode", selection: Binding { store.mode } set: { MediaModeSwitch.select($0) }) {
            ForEach(store.visibleModes) { mode in
                Text(mode == .moviesTV ? "TV" : mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Mode")
    }
}

/// The chip's own glass capsule; on iOS 26 the toolbar already draws one around it.
private struct ChipGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.padding(.horizontal, 4)
        } else {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassBackground(.thinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
        }
    }
}
