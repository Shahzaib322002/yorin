import MangaData
import SwiftUI

/// Opens a chapter in the right reader: a PDF book in the PDF reader, everything else in the web reader.
struct NovelReaderView: View {
    let novelID: Int64
    let chapterID: Int64

    @Environment(AppModel.self) private var app
    @State private var isPDF: Bool?

    var body: some View {
        switch isPDF {
        case true?: NovelPDFReaderView(novelID: novelID, chapterID: chapterID).readingLock(chapter: chapterID)
        case false?: NovelWebReaderView(novelID: novelID, chapterID: chapterID)
        case nil:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .themedBackground()
                .task {
                    let chapter = try? await app.database.novelChapter(id: chapterID)
                    isPDF = chapter.map { $0.url.lowercased().hasSuffix(".pdf") } ?? false
                }
        }
    }
}

/// The web reader: the shared web reader fills the screen, native chrome (title and Aa on top, chapter slider and
/// prev/next below) shows with a tap in the middle. While reading only a thin progress line shows.
struct NovelWebReaderView: View { // swiftlint:disable:this type_body_length
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var model: NovelReaderModel
    @State private var showingSettings = false
    @State private var tracking = false
    @State private var webPage: WebPage?
    #if DEBUG
        @State private var debugSection = NovelSettingsSection.text
    #endif

    init(novelID: Int64, chapterID: Int64) {
        _model = State(initialValue: NovelReaderModel(novelID: novelID, chapterID: chapterID))
    }

    private var theme: NovelReaderPalette {
        NovelReaderPalette(settings: model.settings, systemDark: colorScheme == .dark)
    }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            NovelWebView(
                bridge: model.bridge,
                book: model.book,
                novelID: model.novelID,
                background: theme.background
            )
            .opacity(model.loading || model.failure != nil ? 0 : 1)
            .accessibilityHidden(model.failure != nil)
            .safeAreaInset(edge: .top, spacing: 0) { headerLine }
            .safeAreaInset(edge: .bottom, spacing: 0) { statusLine }
            Color.black.opacity(Double(model.settings.dim) / 100)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            overlay
            if model.finishedBook, model.isBook {
                Color.black.opacity(0.35).ignoresSafeArea()
                NovelEndOfBookCard(model: model, palette: theme, onRate: { tracking = true }, onBack: { dismiss() })
                    .transition(.opacity)
            }
            if model.chromeVisible || model.speaker.active || model.extras.searchBarVisible {
                VStack(spacing: 0) {
                    if model.chromeVisible {
                        topBar
                    }
                    if let toast = model.extras.toast {
                        NovelReaderToast(text: toast, palette: theme).padding(.top, 10)
                    }
                    Spacer()
                    if model.speaker.active {
                        player
                    }
                    if model.extras.searchBarVisible {
                        NovelFindBar(model: model, palette: theme)
                    }
                    if model.chromeVisible {
                        bottomBar
                    }
                }
                .transition(.opacity)
            } else if !model.loading, model.failure == nil,
                      !(model.settings.mode == "paged" && model.settings.showFooter) {
                VStack {
                    Spacer()
                    NovelProgressBar(value: model.progression, height: 3, track: theme.text.opacity(0.22))
                        .padding(.horizontal, 24)
                }
                .padding(.bottom, 6)
                .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        // The reading lock covers novels too, though they aren't in the plan.
        .readingLock(chapter: model.chapter?.id)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(!model.chromeVisible)
        .persistentSystemOverlays(model.chromeVisible ? .automatic : .hidden)
        .animation(
            Motion.gated(.easeInOut(duration: 0.2), reduceMotion: UIAccessibility.isReduceMotionEnabled),
            value: model.chromeVisible
        )
        .readerChrome()
        .task { await model.start(app: app, incognito: preferences.incognitoMode, systemDark: colorScheme == .dark) }
        .onDisappear { model.stop() }
        .onChange(of: colorScheme) { _, scheme in model.appearanceChanged(systemDark: scheme == .dark) }
        .onChange(of: model.settings) { _, _ in model.settingsChanged() }
        .onChange(of: model.perTitle) { _, _ in model.settingsChanged() }
        .onChange(of: model.speaker.state) { _, _ in model.keepAwakeChanged() }
        .task(id: model.chromeVisible ? model.chromeTick : -1) {
            // The bars give way to the page again a few seconds after the last touch.
            guard model.chromeVisible, !Self.keepsChrome else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, !showingSettings, model.extras.sheet == nil, !model.extras.searchOpen,
               !model.finishedBook {
                model.chromeVisible = false
            }
        }
        .sheet(item: Binding(get: { model.extras.sheet }, set: { model.extras.sheet = $0 })) { _ in
            NovelReaderSheet(model: model)
        }
        .sheet(isPresented: Binding(get: { model.extras.searchOpen }, set: { model.extras.searchOpen = $0 })) {
            NovelSearchSheet(model: model)
        }
        .sheet(isPresented: $tracking) {
            NovelTrackingSheet(novelID: model.novelID, title: model.novel?.title ?? "", kind: model.novel?.kind ?? .web)
        }
        .sheet(isPresented: $showingSettings) {
            NovelReaderSettingsSheet(
                settings: $model.settings,
                perTitle: $model.perTitle,
                profiles: $model.profiles,
                systemDark: colorScheme == .dark,
                initialSection: initialSection,
                isBook: model.isBook,
                onProfilesChanged: { model.profilesChanged() }
            )
        }
        #if DEBUG
        .task {
            // Screenshots: `-uitest-novels-sheet <section>` opens the settings sheet, `-uitest-novels-readaloud`
            // starts read aloud once the chapter is open.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-uitest-novels-sheet") {
                let name = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
                debugSection = NovelSettingsSection(rawValue: name) ?? .text
                try? await Task.sleep(for: .seconds(2))
                showingSettings = true
            }
            // Screenshots of the design pass: `-uitest-novels-chrome`, `-uitest-novels-contents <tab>`,
            // `-uitest-novels-search <query>` and `-uitest-novels-end`.
            if arguments.contains("-uitest-novels-chrome") {
                try? await Task.sleep(for: .seconds(2))
                model.chromeVisible = true
            }
            if let index = arguments.firstIndex(of: "-uitest-novels-contents") {
                try? await Task.sleep(for: .seconds(2))
                let name = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
                model.extras.sheet = NovelReaderSheetTab(rawValue: name) ?? .contents
            }
            if let index = arguments.firstIndex(of: "-uitest-novels-search"), arguments.indices.contains(index + 1) {
                try? await Task.sleep(for: .seconds(2))
                model.extras.query = arguments[index + 1]
                model.extras.searchOpen = true
            }
            if arguments.contains("-uitest-novels-end") {
                try? await Task.sleep(for: .seconds(2))
                model.reachedEnd()
            }
            if arguments.contains("-uitest-novels-readaloud") {
                try? await Task.sleep(for: .seconds(2))
                model.toggleReadAloud()
            }
        }
        #endif
        .webViewSheet(page: $webPage) { model.retry() }
        .confirmationDialog(
            "Open this link in Safari?",
            isPresented: Binding(get: { model.pendingLink != nil }, set: {
                if !$0 {
                    model.pendingLink = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Open in Safari") {
                if let url = model.pendingLink {
                    UIApplication.shared.open(url)
                }
                model.pendingLink = nil
            }
            Button("Cancel", role: .cancel) { model.pendingLink = nil }
        } message: {
            Text(model.pendingLink?.absoluteString ?? "")
        }
    }

    private static var keepsChrome: Bool {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-uitest-novels-chrome")
        #else
            false
        #endif
    }

    private var initialSection: NovelSettingsSection {
        #if DEBUG
            debugSection
        #else
            .text
        #endif
    }

    // MARK: Status

    /// The chapter title bar (`header`), above the page.
    @ViewBuilder
    private var headerLine: some View {
        if model.settings.header, !model.chromeVisible, !model.loading, model.failure == nil,
           !(model.settings.mode == "paged" && model.settings.showHeader) {
            Text(model.chapter?.name ?? "")
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(theme.text.opacity(0.65))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 4)
                .accessibilityHidden(true)
        }
    }

    /// Percent, page or time left, the clock and the battery, below the page.
    @ViewBuilder
    private var statusLine: some View {
        let status = model.settings.mode == "paged" && model.settings.showFooter ? nil : model.overlayStatus
        if status != nil || model.settings.clock || model.settings.battery, !model.loading, model.failure == nil {
            HStack(spacing: 12) {
                Text(status ?? "")
                Spacer()
                if model.settings.clock {
                    TimelineView(.everyMinute) { context in
                        Text(context.date, format: .dateTime.hour().minute())
                    }
                }
                if model.settings.battery {
                    NovelBatteryLabel()
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(theme.text.opacity(0.65))
            .padding(.horizontal, 24)
            .padding(.top, 4)
            .padding(.bottom, model.chromeVisible ? 4 : 10)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Read aloud

    private var player: some View {
        let speaker = model.speaker
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                Button { speaker.skip(-1) } label: {
                    Image(systemName: "backward.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous sentence")
                Button { speaker.togglePause() } label: {
                    Image(systemName: speaker.state == .playing ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(speaker.state == .playing ? "Pause reading aloud" : "Resume reading aloud")
                Button { speaker.skip(1) } label: {
                    Image(systemName: "forward.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Next sentence")
                Text(speaker.current?.text ?? String(localized: "Reading aloud…"))
                    .font(.footnote)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Menu {
                    Picker("Speed", selection: $model.settings.ttsRate) {
                        ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                            Text(String(format: "%g×", rate)).tag(rate)
                        }
                    }
                    Picker("Voice", selection: $model.settings.ttsVoice) {
                        Text("System default").tag("")
                        ForEach(NovelSpeaker.voices(), id: \.id) { voice in
                            Text("\(voice.name) (\(voice.language))").tag(voice.id)
                        }
                    }
                } label: {
                    Text(String(format: "%g×", model.settings.ttsRate))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Speed and voice")
                .accessibilityValue(String(format: "%g times", model.settings.ttsRate))
                Button { model.toggleReadAloud() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Stop reading aloud")
            }
        }
        .padding(.horizontal, 8)
        .foregroundStyle(theme.text)
        .background(theme.background.opacity(0.96))
        .overlay(alignment: .top) { Divider().overlay(theme.text.opacity(0.15)) }
        .overlay(alignment: .bottom) { Divider().overlay(theme.text.opacity(0.15)) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Read aloud")
    }

    // MARK: States

    @ViewBuilder
    private var overlay: some View {
        if model.loading {
            VStack(spacing: 12) {
                ProgressView().tint(theme.text)
                Text("Loading chapter…").font(.footnote).foregroundStyle(theme.text.opacity(0.7))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading chapter")
        } else if let failure = model.failure {
            VStack(spacing: 12) {
                NovelErrorView(
                    failure: failure,
                    title: "Couldn't open this chapter",
                    retry: { model.retry() },
                    openWebView: { webPage = WebPage(url: $0) }
                )
                Button("Back") { dismiss() }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack(spacing: 0) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Back")
            Text([model.novel?.title, model.label(model.chapter)].compactMap(\.self).filter { !$0.isEmpty }
                .joined(separator: " \u{B7} "))
                .font(.system(.subheadline, design: .serif, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
            barButton("list.bullet", "Contents") { model.extras.sheet = .contents }
            barButton("magnifyingglass", "Search in the book") { model.extras.searchOpen = true }
            barButton(
                model.extras.bookmarked ? "bookmark.fill" : "bookmark",
                model.extras.bookmarked ? "Remove bookmark" : "Add bookmark"
            ) { model.toggleBookmark() }
            Button {
                showingSettings = true
            } label: {
                Text("Aa")
                    .font(.system(.body, design: .serif, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Reading settings")
            Menu {
                Button(
                    model.speaker.active ? "Stop reading aloud" : "Read aloud",
                    systemImage: model.speaker.active ? "speaker.slash" : "speaker.wave.2"
                ) { model.toggleReadAloud() }
                Button(
                    model.autoRunning ? "Stop auto-scroll" : "Start auto-scroll",
                    systemImage: model.autoRunning ? "pause.circle" : "arrow.down.circle"
                ) { model.toggleAuto() }
                    .disabled(model.speaker.active)
                Button("Book details", systemImage: "info.circle") { dismiss() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 4)
        .foregroundStyle(theme.text)
        .background(theme.background.opacity(0.96).ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Divider().overlay(theme.text.opacity(0.15)) }
    }

    private func barButton(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            action()
            model.chromeTick += 1
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    model.openPrevious()
                    model.chromeTick += 1
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(model.previousChapter == nil)
                .accessibilityLabel("Previous chapter")
                NovelScrubber(
                    value: model.scrubValue,
                    ticks: model.scrubTicks,
                    tint: theme.text,
                    track: theme.text.opacity(0.22),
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
                Button {
                    model.openNext()
                    model.chromeTick += 1
                } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(model.nextChapter == nil)
                .accessibilityLabel("Next chapter")
            }
            .font(.body.weight(.semibold))
            Text(model.finishedBook ? "You reached the end" : model.positionLine)
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(theme.text.opacity(0.75))
                .padding(.bottom, 4)
        }
        .padding(.horizontal, 12)
        .foregroundStyle(theme.text)
        .background(theme.background.opacity(0.96).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider().overlay(theme.text.opacity(0.15)) }
    }
}

/// The battery level for the status line, from `UIDevice`.
struct NovelBatteryLabel: View {
    @State private var level: Float = -1
    @State private var charging = false

    var body: some View {
        Label {
            Text(level >= 0 ? "\(Int(level * 100)) %" : "")
        } icon: {
            Image(systemName: charging ? "battery.100.bolt" : "battery.50")
        }
        .labelStyle(.titleAndIcon)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
            refresh()
        }
        .accessibilityLabel(level >= 0 ? "Battery \(Int(level * 100)) percent" : "Battery")
    }

    private func refresh() {
        level = UIDevice.current.batteryLevel
        charging = [.charging, .full].contains(UIDevice.current.batteryState)
    }
}
