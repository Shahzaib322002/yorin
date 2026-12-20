import MangaData
import NovelCore
import SwiftUI

/// A bare round button of the reader's glass bars.
struct NovelBarButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var tint: Color = .white
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(filled ? Color.white.opacity(0.14) : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The glass bar at the top: back, the book and chapter, search, bookmark, chapters and more.
struct NovelReaderTopBar: View {
    let model: NovelReaderModel
    let webURL: URL?
    let onBack: () -> Void
    let onWebView: () -> Void
    let onDetails: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            NovelBarButton(symbol: "chevron.backward", label: "Back", action: onBack)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.novel?.title ?? "")
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(model.chapterLine)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            NovelBarButton(symbol: "magnifyingglass", label: "Search in the book") {
                model.extras.searchOpen = true
            }
            NovelBarButton(
                symbol: model.extras.bookmarked ? "bookmark.fill" : "bookmark",
                label: model.extras.bookmarked ? "Remove bookmark" : "Add bookmark",
                tint: model.extras.bookmarked ? Color.novelsAccent : .white
            ) { model.toggleBookmark() }
            NovelBarButton(symbol: "list.bullet", label: "Contents") { model.extras.sheet = .contents }
            Menu {
                if webURL != nil {
                    Button("Open in web view", systemImage: "globe", action: onWebView)
                }
                Button("Bookmarks and highlights", systemImage: "highlighter") { model.extras.sheet = .highlights }
                Button("Book details", systemImage: "info.circle", action: onDetails)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .accessibilityLabel("More")
        }
        .padding(8)
        .readerBar()
        .padding(.horizontal, 10)
        .foregroundStyle(.white)
        .tint(Color.novelsAccent)
        .environment(\.colorScheme, .dark)
    }
}

/// The glass card at the bottom: previous and next chapter around the progress slider, then the icon bar.
struct NovelReaderBottomBar: View {
    @Bindable var model: NovelReaderModel
    let onQuick: (NovelQuickTab) -> Void
    let onSettings: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Capsule().fill(.white.opacity(0.35)).frame(width: 36, height: 5)
                .accessibilityHidden(true)
            slider
            icons
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .readerBar()
        .padding(.horizontal, 10)
        // Swiping the card up opens the quick settings, as the manga reader's.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            if drag.translation.height < -40, abs(drag.translation.height) > abs(drag.translation.width) {
                onQuick(.reading)
            }
        })
        .foregroundStyle(.white)
        .tint(Color.novelsAccent)
        .environment(\.colorScheme, .dark)
    }

    private var slider: some View {
        HStack(spacing: 8) {
            NovelBarButton(symbol: "chevron.backward", label: "Previous chapter", filled: true) {
                model.openPrevious()
                model.chromeTick += 1
            }
            .disabled(model.previousChapter == nil)
            .opacity(model.previousChapter == nil ? 0.4 : 1)
            VStack(spacing: 4) {
                NovelScrubber(
                    value: model.scrubValue,
                    ticks: model.scrubTicks,
                    tint: .white,
                    track: .white.opacity(0.25),
                    thumb: .white,
                    label: { model.scrubLabel($0) },
                    accessibilityName: model.segments == nil ? "Position in chapter" : "Position in the book",
                    onCommit: { model.scrub(to: $0) },
                    onAdjust: { direction in
                        if model.segments != nil {
                            if direction > 0 {
                                model.openNext()
                            } else {
                                model.openPrevious()
                            }
                        } else {
                            model.seek(to: model.progression + Double(direction) * 0.1)
                        }
                    },
                    onInteract: { model.chromeTick += 1 }
                )
                HStack {
                    Text(model.pageLine)
                    Spacer(minLength: 8)
                    Text(model.finishedBook ? String(localized: "You reached the end") : model.progressLine)
                }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.white.opacity(0.72))
                .accessibilityElement(children: .combine)
            }
            NovelBarButton(symbol: "chevron.forward", label: "Next chapter", filled: true) {
                model.openNext()
                model.chromeTick += 1
            }
            .disabled(model.nextChapter == nil)
            .opacity(model.nextChapter == nil ? 0.4 : 1)
        }
    }

    private var icons: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("Reading mode", selection: Binding(
                    get: { model.readingMode },
                    set: { model.readingMode = $0 }
                )) {
                    ForEach(NovelReadingMode.allCases) { mode in
                        Label(String(localized: mode.title), systemImage: mode.systemImage).tag(mode)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.readingMode.systemImage).font(.system(size: 16, weight: .semibold))
                    Text(model.readingMode.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(.white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
            }
            .accessibilityLabel("Reading mode")
            .accessibilityValue(String(localized: model.readingMode.title))
            Button { onQuick(.text) } label: {
                Text("Aa")
                    .font(.system(.body, design: .serif, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 40)
                    .background(.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Text and page")
            Spacer(minLength: 0)
            pill("speaker.wave.2", "Read aloud") { model.toggleReadAloud() }
            if model.autoScrollAvailable {
                autoScrollButton
            }
            pill("slider.horizontal.3", "Quick settings") { onQuick(.reading) }
            pill("gearshape", "Settings", action: onSettings)
        }
    }

    private func pill(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Tap to start or pause; hold for the speed.
    private var autoScrollButton: some View {
        Menu {
            Section("Auto-scroll speed") {
                Picker("Speed", selection: Binding(
                    get: { NovelAutoScroll.clamped(model.settings.autoScroll) },
                    set: { model.setAutoSpeed($0) }
                )) {
                    ForEach(Array(NovelAutoScroll.steps), id: \.self) { step in
                        Text(NovelAutoScroll.label(step: step)).tag(step)
                    }
                }
            }
        } label: {
            Image(systemName: model.autoRunning ? "pause.fill" : "play.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(model.autoRunning ? Color.novelsOnAccent : .white)
                .frame(width: 40, height: 40)
                .background(model.autoRunning ? Color.novelsAccent : .white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        } primaryAction: {
            model.toggleAuto()
            model.chromeTick += 1
        }
        .accessibilityLabel(model.autoRunning ? "Pause auto-scroll" : "Auto-scroll")
    }
}
