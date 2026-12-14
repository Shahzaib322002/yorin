import NovelCore
import PDFKit
import SwiftUI

/// The PDF reader: PDFKit's view fills the screen on a desk in the chosen theme; a tap in the middle shows the same
/// bars as the EPUB reader (title, contents, search, display on top; whole-book scrubber and status below).
struct NovelPDFReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var model: NovelPDFReaderModel

    init(novelID: Int64, chapterID: Int64) {
        _model = State(initialValue: NovelPDFReaderModel(novelID: novelID, chapterID: chapterID))
    }

    private var theme: PdfReading.Theme {
        model.viewPrefs.theme
    }

    private var ink: Color {
        Color(hexString: theme.desk.fg)
    }

    private var desk: Color {
        Color(hexString: theme.desk.bg)
    }

    var body: some View {
        ZStack {
            desk.ignoresSafeArea()
            if let document = model.document {
                NovelPDFView(
                    model: model,
                    document: document,
                    config: NovelPDFConfig(
                        prefs: model.viewPrefs,
                        book: model.bookPrefs,
                        matches: model.finder.matches,
                        matchAt: model.finder.at
                    )
                )
                .pdfLook(theme: theme, brightness: model.viewPrefs.brightness)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .bottom, spacing: 0) { statusLine }
                .accessibilityLabel("Page \(model.page + 1) of \(model.pages)")
            }
            overlay
            if model.chromeVisible || model.searchOpen {
                VStack(spacing: 0) {
                    if model.chromeVisible {
                        topBar
                    }
                    Spacer()
                    if model.searchOpen {
                        PDFFindBar(model: model, ink: ink, desk: desk)
                    }
                    if model.chromeVisible {
                        bottomBar
                    }
                }
                .transition(.opacity)
            } else if model.document != nil {
                VStack {
                    Spacer()
                    NovelProgressBar(value: model.progress, height: 3, track: ink.opacity(0.22))
                        .padding(.horizontal, 24)
                }
                .padding(.bottom, 6)
                .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, theme == .paper || theme == .sepia ? .light : .dark)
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
        .task { await model.start(app: app, incognito: preferences.incognitoMode) }
        .onDisappear { model.stop() }
        .task(id: model.chromeVisible ? model.chromeTick : -1) {
            // The bars give way to the page again a few seconds after the last touch.
            guard model.chromeVisible, !Self.keepsChrome else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, !model.showingSettings, model.sheet == nil, !model.searchOpen {
                model.chromeVisible = false
            }
        }
        .sheet(item: $model.sheet) { tab in
            NovelPDFContentsSheet(model: model, initial: tab)
        }
        .sheet(isPresented: $model.showingSettings) {
            NovelPDFSettingsSheet(model: model)
        }
        #if DEBUG
        .task { await Self.debugOpen(model) }
        #endif
    }

    private static var keepsChrome: Bool {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-uitest-novels-chrome")
        #else
            false
        #endif
    }

    #if DEBUG
        /// Screenshots: `-uitest-novels-chrome`, `-uitest-novels-contents <contents|pages>`,
        /// `-uitest-novels-pdf-settings`, `-uitest-novels-search <query>`.
        private static func debugOpen(_ model: NovelPDFReaderModel) async {
            let arguments = ProcessInfo.processInfo.arguments
            try? await Task.sleep(for: .seconds(2))
            if arguments.contains("-uitest-novels-chrome") {
                model.chromeVisible = true
            }
            if let index = arguments.firstIndex(of: "-uitest-novels-contents") {
                let name = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
                model.sheet = PDFReaderSheet(rawValue: name) ?? .contents
            }
            if arguments.contains("-uitest-novels-pdf-settings") {
                model.showingSettings = true
            }
            if let index = arguments.firstIndex(of: "-uitest-novels-search"), arguments.indices.contains(index + 1) {
                model.query = arguments[index + 1]
                model.searchOpen = true
                model.runSearch()
            }
        }
    #endif

    // MARK: States

    @ViewBuilder
    private var overlay: some View {
        if model.loading {
            ProgressView("Opening…").tint(ink).foregroundStyle(ink)
        } else if let failure = model.failure {
            VStack(spacing: 12) {
                ContentUnavailableView(
                    "Couldn't open this book",
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure)
                )
                Button("Back") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
        }
    }

    /// "p. 12 / 340 · 3%" under the page while the bars are away.
    @ViewBuilder
    private var statusLine: some View {
        if !model.chromeVisible, !model.searchOpen, model.document != nil {
            Text(model.status)
                .font(.caption.monospacedDigit())
                .foregroundStyle(ink.opacity(0.65))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .accessibilityHidden(true)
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
            Text(model.novel?.title ?? "")
                .font(.system(.subheadline, design: .serif, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
            barButton("list.bullet", "Contents and pages") { model.sheet = .contents }
            barButton("magnifyingglass", "Search in the book") { model.searchOpen = true }
            barButton("textformat.size", "Display") { model.showingSettings = true }
            Menu {
                Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom(1) }
                Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom(-1) }
                Button("Fit page", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
                    model.setFit(.page)
                }
                Button("Fit width", systemImage: "arrow.left.and.right") { model.setFit(.width) }
                Button("Book details", systemImage: "info.circle") { dismiss() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 4)
        .foregroundStyle(ink)
        .background(desk.opacity(0.96).ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Divider().overlay(ink.opacity(0.15)) }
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

    /// One step in or out from the scale in use.
    private func zoom(_ direction: Int) {
        let base = model.bookPrefs.fit == .custom ? model.bookPrefs.zoom : 1
        model.setFit(.custom, zoom: PdfReading.zoomStep(from: base, direction: direction))
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    model.step?(-1)
                    model.chromeTick += 1
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(model.page == 0)
                .accessibilityLabel("Previous page")
                NovelScrubber(
                    value: model.scrubValue,
                    ticks: model.scrubTicks,
                    tint: ink,
                    track: ink.opacity(0.22),
                    label: { "p. \(scrubPage($0) + 1)" },
                    accessibilityName: "Position in the book",
                    onCommit: { model.seek(to: scrubPage($0)) },
                    onAdjust: { model.seek(to: model.page + $0) },
                    onInteract: { model.chromeTick += 1 }
                )
                Button {
                    model.step?(1)
                    model.chromeTick += 1
                } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(model.page + 1 >= model.pages)
                .accessibilityLabel("Next page")
            }
            .font(.body.weight(.semibold))
            Text(model.status)
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(ink.opacity(0.75))
                .padding(.bottom, 4)
        }
        .padding(.horizontal, 12)
        .foregroundStyle(ink)
        .background(desk.opacity(0.96).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider().overlay(ink.opacity(0.15)) }
    }

    private func scrubPage(_ value: Double) -> Int {
        PdfReading.clampPage(Int((value * Double(max(0, model.pages - 1))).rounded()), total: model.pages)
    }
}

extension View {
    /// The page's look: Night and Black invert the page and turn the hue back so photos stay plausible, Sepia warms
    /// it, brightness dims or lifts it. The desk behind is not touched.
    @ViewBuilder
    func pdfLook(theme: PdfReading.Theme, brightness: Double) -> some View {
        let dim = min(1, brightness)
        let lift = max(0, brightness - 1)
        if theme.inverts {
            colorInvert()
                .hueRotation(.degrees(180))
                .colorMultiply(Color(white: theme.invertStrength < 1 ? 0.9 : 1))
                .colorMultiply(Color(white: dim))
                .brightness(lift)
        } else if theme == .sepia {
            colorMultiply(Color(red: 1, green: 0.93, blue: 0.8))
                .colorMultiply(Color(white: dim))
                .brightness(lift)
        } else {
            colorMultiply(Color(white: dim)).brightness(lift)
        }
    }
}

/// The bar that stays while a search is on: a field, the match count, previous and next, and close.
private struct PDFFindBar: View {
    let model: NovelPDFReaderModel
    let ink: Color
    let desk: Color
    @FocusState private var focused: Bool

    var body: some View {
        let finder = model.finder
        HStack(spacing: 4) {
            TextField("Search in the book", text: Bindable(model).query)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { model.runSearch() }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if finder.searching {
                ProgressView().frame(width: 44, height: 44)
            } else if !finder.matches.isEmpty {
                Text("\(finder.at + 1) of \(finder.matches.count)")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 56)
            } else if !model.query.isEmpty {
                Text("No matches").font(.footnote.weight(.semibold))
            }
            Button { model.stepSearch(-1) } label: {
                Image(systemName: "chevron.up").frame(width: 44, height: 44)
            }
            .disabled(finder.matches.isEmpty)
            .accessibilityLabel("Previous match")
            Button { model.stepSearch(1) } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44)
            }
            .disabled(finder.matches.isEmpty)
            .accessibilityLabel("Next match")
            Button { model.closeSearch() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close search")
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .background(desk.opacity(0.96))
        .overlay(alignment: .top) { Divider().overlay(ink.opacity(0.15)) }
        .task { focused = model.query.isEmpty }
    }
}
