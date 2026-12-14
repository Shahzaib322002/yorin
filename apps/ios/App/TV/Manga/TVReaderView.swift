import MangaCore
import SwiftUI

/// What can hold focus in the reader: the page surface that takes the remote, or one of the overlay's buttons.
enum TVReaderFocus: Hashable {
    case surface, previous, direction, next, close
}

/// The reader for the Siri Remote: pages fit to the screen (or a long strip), Left and Right turn them, a click shows
/// the overlay (chapter, page, next and previous chapter, reading direction), and Menu closes it, then the reader.
struct TVReaderScreen: View {
    let mangaID: Int64
    let chapterID: Int64
    @Environment(TVModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: TVReaderModel
    @State private var overlay = false
    @FocusState private var focus: TVReaderFocus?

    init(mangaID: Int64, chapterID: Int64) {
        self.mangaID = mangaID
        self.chapterID = chapterID
        _model = State(initialValue: TVReaderModel(mangaID: mangaID))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                content(size: proxy.size)
                if let toast = model.toast {
                    TVReaderToast(text: toast)
                        .transition(.opacity)
                }
                if model.endReached {
                    endCard
                } else if overlay {
                    TVReaderOverlay(model: model, focus: $focus, close: { dismiss() })
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: overlay)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.toast)
            .task {
                model.configure(size: proxy.size, scale: displayScale)
                await model.start(chapterID: chapterID, app: app)
                #if DEBUG
                    await debugLaunch()
                #endif
            }
            .onChange(of: proxy.size) { _, size in model.configure(size: size, scale: displayScale) }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onExitCommand {
            if overlay {
                overlay = false
                focus = .surface
            } else {
                dismiss()
            }
        }
        .onChange(of: overlay) { _, shown in
            focus = shown ? .direction : .surface
        }
        .onDisappear { Task { await model.close() } }
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        switch model.phase {
        case .loading:
            VStack(spacing: TVTheme.space3) {
                ProgressView().scaleEffect(1.6)
                Text("Opening the chapter…").font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            }
        case let .failed(message):
            VStack(spacing: TVTheme.space3) {
                TVErrorState(what: "Couldn't open the reader", detail: message) {
                    Task { await model.start(chapterID: chapterID, app: app) }
                }
                Button("Close") { dismiss() }.tvFocusable("reader.close")
            }
        case .ready:
            Group {
                if model.isStrip {
                    TVStripViewer(model: model, size: size, focus: $focus) { overlay = true }
                        .id("strip-\(model.chapterRevision)")
                } else {
                    TVPagedViewer(model: model, focus: $focus) { overlay = true }
                }
            }
            .disabled(overlay || model.endReached)
        }
    }

    private var endCard: some View {
        VStack(spacing: TVTheme.space3) {
            Image(systemName: "checkmark.seal").font(.system(size: 72, weight: .light)).foregroundStyle(TVTheme.accent)
            Text("You're up to date").font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
            Text(model.manga?.title ?? "").font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            HStack(spacing: TVTheme.space3) {
                Button { dismiss() } label: { Label("Close", systemImage: "xmark").font(TVTheme.Fonts.button) }
                    .buttonStyle(TVPrimaryButtonStyle())
                    .focused($focus, equals: .close)
                Button { model.dismissEnd() } label: {
                    Label("Back to the last page", systemImage: "arrow.uturn.backward").font(TVTheme.Fonts.button)
                }
                .buttonStyle(.bordered)
                .focused($focus, equals: .previous)
            }
            .focusSection()
        }
        .padding(TVTheme.space6)
        .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .onAppear { focus = .close }
    }

    #if DEBUG
        /// `-tvMangaPageStart n`, `-tvOverlay` and `-tvMangaEnd` set up a state for screenshots.
        private func debugLaunch() async {
            guard TVSeed.enabled else { return }
            if let text = TVSeed.value("-tvMangaPageStart"), let page = Int(text) {
                model.debugJump(to: page)
            }
            try? await Task.sleep(for: .seconds(1.5))
            if CommandLine.arguments.contains("-tvMangaEnd") {
                await model.advance()
            } else if CommandLine.arguments.contains("-tvOverlay") {
                overlay = true
            } else {
                focus = .surface
            }
        }
    #endif
}

/// A page image without chrome: the surface that takes the remote shows no focus effect.
private struct TVSurfaceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

// MARK: Paged

/// One page at a time, fit to the screen. Left and Right (or Down and Up when reading vertically) turn it.
private struct TVPagedViewer: View {
    let model: TVReaderModel
    var focus: FocusState<TVReaderFocus?>.Binding
    let toggleOverlay: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.pages.indices.contains(model.pageIndex) {
                TVPageFit(page: model.pages[model.pageIndex])
                    .id(model.pages[model.pageIndex].id)
                    .transition(.opacity)
            }
            Button {
                if model.pages.indices.contains(model.pageIndex), case .failed = model.pages[model.pageIndex].state {
                    model.retry(model.pages[model.pageIndex])
                } else {
                    toggleOverlay()
                }
            } label: {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(TVSurfaceStyle())
            .focusEffectDisabled()
            .focused(focus, equals: .surface)
            .onMoveCommand { move in
                let step = ReaderPageTurn.step(Self.move(move), flow: model.flow)
                guard step != 0 else { return }
                Task { await model.turn(by: step) }
            }
            .onPlayPauseCommand { toggleOverlay() }
            .accessibilityLabel("Page \(model.pageIndex + 1) of \(model.pages.count)")
            .accessibilityHint("Turns the page with left and right")
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.pageIndex)
    }

    static func move(_ direction: MoveCommandDirection) -> ReaderMove {
        switch direction {
        case .left: .left
        case .right: .right
        case .up: .up
        default: .down
        }
    }
}

/// A page fit inside the screen, with its states: loading, failed.
private struct TVPageFit: View {
    let page: TVReaderPage

    var body: some View {
        ZStack {
            switch page.state {
            case .ready:
                VStack(spacing: 0) {
                    ForEach(Array(page.bands.enumerated()), id: \.offset) { _, band in
                        Image(decorative: band, scale: 1)
                            .resizable()
                            .aspectRatio(CGFloat(band.width) / CGFloat(band.height), contentMode: .fit)
                    }
                }
                .aspectRatio(page.aspect ?? 0.66, contentMode: .fit)
            case .failed:
                VStack(spacing: TVTheme.space2) {
                    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 64, weight: .light))
                    Text("This page didn't load").font(TVTheme.Fonts.headline)
                    Text("Press the click pad to try again.").font(TVTheme.Fonts.body)
                }
                .foregroundStyle(TVTheme.secondary)
            default:
                ProgressView().scaleEffect(1.4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Strip

/// A long strip: the pages stacked at one width, scrolled with Up and Down in steps (the layout and its rules are
/// `ReaderStripLayout`, tested in MangaCore).
private struct TVStripViewer: View {
    let model: TVReaderModel
    let size: CGSize
    var focus: FocusState<TVReaderFocus?>.Binding
    let toggleOverlay: () -> Void

    @State private var layout: ReaderStripLayout
    @State private var offset: Double
    /// +1 or -1 after the first press at the strip's end or start: the next press changes chapter.
    @State private var armed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        model: TVReaderModel,
        size: CGSize,
        focus: FocusState<TVReaderFocus?>.Binding,
        toggleOverlay: @escaping () -> Void
    ) {
        self.model = model
        self.size = size
        self.focus = focus
        self.toggleOverlay = toggleOverlay
        var layout = ReaderStripLayout(
            width: Double(TVReaderModel.stripWidth),
            viewHeight: Double(size.height),
            pageCount: model.pages.count
        )
        var start = 0.0
        for (index, page) in model.pages.enumerated() {
            if let aspect = page.aspect {
                _ = layout.setAspect(Double(aspect), at: index, keeping: 0)
            }
        }
        let tops = layout.tops
        if tops.indices.contains(model.startPage) {
            start = layout.clamp(tops[model.startPage])
        }
        _layout = State(initialValue: layout)
        _offset = State(initialValue: start)
    }

    var body: some View {
        let tops = layout.tops
        let visible = layout.visible(at: offset, margin: 1400)
        let aspects = model.pages.map(\.aspect)
        ZStack(alignment: .top) {
            ForEach(Array(visible), id: \.self) { index in
                if model.pages.indices.contains(index), tops.indices.contains(index) {
                    TVStripPage(page: model.pages[index], height: layout.height(of: index)) {
                        model.retry(model.pages[index])
                    }
                    .frame(width: CGFloat(layout.width), height: CGFloat(layout.height(of: index)))
                    .offset(y: CGFloat(tops[index] - offset))
                }
            }
            Button {
                toggleOverlay()
            } label: {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(TVSurfaceStyle())
            .focusEffectDisabled()
            .focused(focus, equals: .surface)
            .onMoveCommand { move in
                switch move {
                case .down: scroll(forward: true)
                case .up: scroll(forward: false)
                default: break
                }
            }
            .onPlayPauseCommand { toggleOverlay() }
            .accessibilityLabel("Page \(model.pageIndex + 1) of \(model.pages.count)")
            .accessibilityHint("Scrolls with up and down")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .onChange(of: aspects) { _, new in
            for (index, aspect) in new.enumerated() {
                if let aspect {
                    offset = layout.setAspect(Double(aspect), at: index, keeping: offset)
                }
            }
        }
        .onChange(of: offset) { _, _ in moved() }
        .task { moved() }
    }

    private func scroll(forward: Bool) {
        let target = layout.scrolled(from: offset, forward: forward)
        if target == offset {
            // At the end or the start: the second press moves on to the next or the previous chapter.
            if armed == (forward ? 1 : -1) {
                armed = 0
                Task {
                    if forward {
                        await model.advance()
                    } else {
                        await model.goPrevious()
                    }
                }
            } else {
                armed = forward ? 1 : -1
            }
            return
        }
        armed = 0
        if reduceMotion {
            offset = target
        } else {
            withAnimation(.easeOut(duration: 0.28)) { offset = target }
        }
    }

    private func moved() {
        var page = layout.pageIndex(at: offset)
        if layout.isAtEnd(offset) {
            page = max(0, model.pages.count - 1)
        }
        model.stripShowing(page: page)
        model.ensureLoaded(around: page, behind: 1, ahead: 5)
    }
}

/// One page of the strip: its image bands stacked, or a quiet placeholder while it loads.
private struct TVStripPage: View {
    let page: TVReaderPage
    let height: Double
    let retry: () -> Void

    var body: some View {
        switch page.state {
        case .ready:
            VStack(spacing: 0) {
                ForEach(Array(page.bands.enumerated()), id: \.offset) { _, band in
                    Image(decorative: band, scale: 1)
                        .resizable()
                        .aspectRatio(CGFloat(band.width) / CGFloat(band.height), contentMode: .fit)
                }
            }
        case .failed:
            VStack(spacing: TVTheme.space2) {
                Image(systemName: "photo.badge.exclamationmark").font(.system(size: 48, weight: .light))
                Text("Page \(page.index + 1) didn't load").font(TVTheme.Fonts.body)
            }
            .foregroundStyle(TVTheme.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TVTheme.surface.opacity(0.4))
        default:
            ZStack {
                TVTheme.surface.opacity(0.35)
                ProgressView()
            }
        }
    }
}

// MARK: Overlay

/// The click overlay: where you are, and the few things you can change.
private struct TVReaderOverlay: View {
    let model: TVReaderModel
    var focus: FocusState<TVReaderFocus?>.Binding
    let close: () -> Void

    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: TVTheme.space3) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.manga?.title ?? "")
                        .font(TVTheme.Fonts.captionMedium).foregroundStyle(TVTheme.secondary).lineLimit(1)
                    Text(model.current?.name ?? "")
                        .font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text).lineLimit(1)
                }
                HStack(spacing: TVTheme.space3) {
                    Text("Page \(min(model.pageIndex + 1, max(1, model.pages.count))) / \(model.pages.count)")
                        .font(TVTheme.Fonts.bodyMedium).foregroundStyle(TVTheme.text)
                        .monospacedDigit()
                    progress
                }
                HStack(spacing: TVTheme.space3) {
                    Button { Task { await model.goPrevious() } } label: {
                        Label("Previous chapter", systemImage: "backward.end.fill").font(TVTheme.Fonts.button)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.previousChapter == nil)
                    .focused(focus, equals: .previous)
                    Button { Task { await model.cycleMode() } } label: {
                        Label(TVReaderSettings.title(model.mode), systemImage: model.mode.systemImage)
                            .font(TVTheme.Fonts.button)
                    }
                    .buttonStyle(TVPrimaryButtonStyle())
                    .focused(focus, equals: .direction)
                    .accessibilityLabel("Reading direction: \(TVReaderSettings.title(model.mode))")
                    .accessibilityHint("Changes the reading direction")
                    Button { Task { await model.advance() } } label: {
                        Label("Next chapter", systemImage: "forward.end.fill").font(TVTheme.Fonts.button)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.nextChapter == nil)
                    .focused(focus, equals: .next)
                }
                .focusSection()
                Text("Menu closes this, then the reader.")
                    .font(TVTheme.Fonts.caption).foregroundStyle(TVTheme.secondary)
            }
            .padding(TVTheme.space5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.85), .black.opacity(0.95)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
            .padding(.horizontal, TVTheme.safeSide - TVTheme.space5)
        }
    }

    private var progress: some View {
        GeometryReader { proxy in
            let fraction = model.pages.count > 1 ? Double(model.pageIndex) / Double(model.pages.count - 1) : 1
            ZStack(alignment: model.mode == .rightToLeft ? .trailing : .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(TVTheme.accent).frame(width: max(10, proxy.size.width * fraction))
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

private struct TVReaderToast: View {
    let text: String

    var body: some View {
        VStack {
            Spacer()
            Text(text)
                .font(TVTheme.Fonts.bodyMedium)
                .foregroundStyle(TVTheme.text)
                .padding(.horizontal, TVTheme.space4)
                .padding(.vertical, TVTheme.space2)
                .background(.black.opacity(0.78), in: Capsule())
                .padding(.bottom, TVTheme.space6)
        }
        .allowsHitTesting(false)
    }
}
