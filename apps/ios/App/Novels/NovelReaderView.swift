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
struct NovelWebReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var model: NovelReaderModel
    @State private var showingSettings = false
    @State private var tracking = false
    @State private var webPage: WebPage?
    /// The quick settings are open, on this tab.
    @State private var quickOpen = false
    @State private var quickTab = NovelQuickTab.reading
    /// The chapter's page on its site, for "Open in web view"; nil for a book file.
    @State private var chapterWebURL: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                background: theme.background,
                onHighlight: { model.highlightSelection() },
                onReadAloud: { model.bridge.send(["type": "readAloudSelection"]) }
            )
            .opacity(model.loading || model.failure != nil ? 0 : 1)
            .accessibilityHidden(model.failure != nil)
            .overlay(alignment: .top) { scrollFade(top: true) }
            .overlay(alignment: .bottom) { scrollFade(top: false) }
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
            chrome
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
        .task(id: model.chapter?.id) {
            guard let novel = model.novel, let chapter = model.chapter else {
                chapterWebURL = nil
                return
            }
            chapterWebURL = await app.novels.chapterPageURL(novel, chapter: chapter)
        }
        .onChange(of: model.chromeVisible) { _, _ in
            // A tap on the page while the quick settings are open closes them and keeps the bars.
            if quickOpen {
                quickOpen = false
                model.chromeVisible = true
            }
        }
        .onDisappear { model.stop() }
        .onChange(of: colorScheme) { _, scheme in model.appearanceChanged(systemDark: scheme == .dark) }
        .onChange(of: model.settings) { _, _ in model.settingsChanged() }
        .onChange(of: model.perTitle) { _, _ in model.settingsChanged() }
        .onChange(of: model.speaker.state) { _, _ in model.keepAwakeChanged() }
        .task(id: model.chromeVisible ? model.chromeTick : -1) {
            // The bars give way to the page again a few seconds after the last touch.
            guard model.chromeVisible, !Self.keepsChrome else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, !showingSettings, !quickOpen, model.extras.sheet == nil, !model.extras.searchOpen,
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
            if let index = arguments.firstIndex(of: "-uitest-novels-quick") {
                try? await Task.sleep(for: .seconds(2))
                quickTab = arguments.indices.contains(index + 1)
                    ? NovelQuickTab(rawValue: arguments[index + 1]) ?? .reading : .reading
                quickOpen = true
            }
            if let index = arguments.firstIndex(of: "-uitest-novels-mode"), arguments.indices.contains(index + 1) {
                try? await Task.sleep(for: .seconds(1))
                model.readingMode = NovelReadingMode(rawValue: arguments[index + 1]) ?? .paged
            }
            if let index = arguments.firstIndex(of: "-uitest-novels-seek"), arguments.indices.contains(index + 1) {
                try? await Task.sleep(for: .seconds(6))
                model.seek(to: Double(arguments[index + 1]) ?? 0)
            }
            // `-uitest-novels-next <n>` scrolls n screens on after the seek (to cross into the next chapter).
            if let index = arguments.firstIndex(of: "-uitest-novels-next"), arguments.indices.contains(index + 1) {
                try? await Task.sleep(for: .seconds(8))
                for _ in 0 ..< (Int(arguments[index + 1]) ?? 1) {
                    model.bridge.send(["type": "next"])
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
            // `-uitest-novels-select` selects the first paragraph, as a long press would (the system menu itself needs
            // a touch: `NovelReaderWKWebView.selectionMenu` is covered by a unit test).
            if arguments.contains("-uitest-novels-select") {
                try? await Task.sleep(for: .seconds(6))
                model.bridge.evaluate(
                    "var p=document.querySelector('.nr-flow p.nr-b'); var r=document.createRange();"
                        + "r.selectNodeContents(p); var s=getSelection(); s.removeAllRanges(); s.addRange(r);"
                )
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

    /// In the scroll modes the text fades out under the status lines instead of being cut off by a hard edge.
    @ViewBuilder
    private func scrollFade(top: Bool) -> some View {
        if model.settings.mode == "scroll", !model.loading, model.failure == nil {
            LinearGradient(
                colors: [theme.background, theme.background.opacity(0)],
                startPoint: top ? .top : .bottom,
                endPoint: top ? .bottom : .top
            )
            .frame(height: 30)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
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

    /// The bars over the page: the glass top bar and bottom card when it is tapped; while the book is read aloud, the
    /// read-aloud panel instead; the quick settings over everything.
    @ViewBuilder
    private var chrome: some View {
        let speaking = model.speaker.active
        let showBars = model.chromeVisible && !speaking && !quickOpen
        VStack(spacing: 8) {
            if showBars {
                NovelReaderTopBar(
                    model: model,
                    webURL: chapterWebURL,
                    onBack: { dismiss() },
                    onWebView: { chapterWebURL.map { webPage = WebPage(url: $0) } },
                    onDetails: { dismiss() }
                )
                .transition(barTransition(edge: .top))
            } else if speaking, !quickOpen {
                NovelReadAloudTopPill(model: model) { dismiss() }
                    .transition(barTransition(edge: .top))
            }
            if let toast = model.extras.toast {
                NovelReaderToast(text: toast, palette: theme)
            }
            Spacer(minLength: 0)
            if model.appendFailure != nil, model.continuousActive, !quickOpen {
                appendRetry
            } else if model.appending, model.continuousActive, !showBars, !speaking {
                Text("Loading the next chapter…")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if model.extras.searchBarVisible, !quickOpen {
                NovelFindBar(model: model, palette: theme)
            }
            if quickOpen {
                NovelReaderQuickSettings(
                    model: model,
                    tab: $quickTab,
                    onAll: {
                        quickOpen = false
                        showingSettings = true
                    },
                    onClose: { quickOpen = false }
                )
                .transition(barTransition(edge: .bottom))
            } else if speaking {
                NovelReadAloudPanel(model: model)
                    .transition(barTransition(edge: .bottom))
            } else if showBars {
                NovelReaderBottomBar(
                    model: model,
                    onQuick: { tab in
                        quickTab = tab
                        quickOpen = true
                    },
                    onSettings: { showingSettings = true }
                )
                .transition(barTransition(edge: .bottom))
            }
        }
        .padding(.top, 4)
        .padding(.bottom, quickOpen ? 0 : 20)
        .animation(
            Motion.gated(.easeInOut(duration: 0.2), reduceMotion: reduceMotion),
            value: model.chromeVisible
        )
        .animation(Motion.gated(.easeInOut(duration: 0.2), reduceMotion: reduceMotion), value: quickOpen)
        .animation(Motion.gated(.easeInOut(duration: 0.2), reduceMotion: reduceMotion), value: speaking)
    }

    private func barTransition(edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: edge))
    }

    /// The next chapter of the continuous scroll could not be loaded.
    private var appendRetry: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            Text(model.appendFailure?.message ?? "")
                .font(.footnote)
                .lineLimit(2)
            Button("Retry") { model.retryAppend() }
                .buttonStyle(.borderedProminent)
                .tint(Color.novelsAccent)
                .foregroundStyle(Color.novelsOnAccent)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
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
