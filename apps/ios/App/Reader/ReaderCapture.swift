import ExtensionRuntime
import MangaCore
import SwiftUI

/// What the reader's screenshot actions need to know about the moment they start.
struct ReaderCaptureContext {
    let model: ReaderModel
    let app: AppModel
    let scroller: StripScroller
    /// The page shown in paged modes (nil on a transition).
    let currentPage: ReaderPage?
    let sidePadding: Int
    /// The long strip's gap between pages, in points.
    var gap: CGFloat = 0
}

/// The reader's screenshots: J2K's long tap page actions (share, save), long screenshots over
/// the strip and stylised screenshots of what is on screen.
@MainActor
@Observable
final class ReaderCapture {
    /// J2K's "long tap dialog" setting.
    nonisolated static let longTapKey = "reader_long_tap"

    var longCapture: LongCaptureRequest?
    var stylised: StylisedShotRequest?
    /// The social action on what is on screen (Friends builds: "Make a card").
    var socialSheet: SocialSheet?
    /// The page shown with Live Text (`ReaderLiveTextView`).
    var liveText: ReaderPage?
    /// While pages are being stitched.
    var working = false

    // MARK: Actions

    /// Opens the long screenshot screen over what is on screen (from `page`'s top when given).
    func startLongCapture(_ context: ReaderCaptureContext, from page: ReaderPage? = nil) {
        guard let region = region(context, from: page) else {
            context.model.toast = "Go to a page to take a screenshot"
            return
        }
        // The capture screen pulls the selection's edges onto the screen as it opens.
        longCapture = LongCaptureRequest(
            pages: region.pages,
            selection: region.selection,
            scrollTo: region.selection.top,
            info: info(context)
        )
    }

    /// The stylised screenshot of what is on screen (or of `page`, whole).
    func styliseVisible(_ context: ReaderCaptureContext, page: ReaderPage? = nil) async {
        guard let region = region(context, from: page) else {
            context.model.toast = "Go to a page to take a screenshot"
            return
        }
        working = true
        defer { working = false }
        guard let shot = await ReaderShot.stitch(
            pages: region.pages,
            selection: region.selection,
            source: context.model.source
        ) else {
            context.model.toast = "The page has not loaded yet"
            return
        }
        stylised = StylisedShotRequest(image: shot.image, info: info(context, plan: shot.plan, pages: region.pages))
    }

    /// Opens the social action's sheet (the card maker) over what is on screen (or `page`, whole).
    func makeCard(_ context: ReaderCaptureContext, page: ReaderPage? = nil) async {
        guard let region = region(context, from: page) else {
            context.model.toast = "Go to a page to make a card"
            return
        }
        working = true
        defer { working = false }
        guard let shot = await ReaderShot.stitch(
            pages: region.pages,
            selection: region.selection,
            source: context.model.source
        ), let series = info(context).series, let social = Social.features else {
            context.model.toast = "The page has not loaded yet"
            return
        }
        socialSheet = social.captureSheet(image: shot.image, series: series)
    }

    func share(_ page: ReaderPage, _ context: ReaderCaptureContext) async {
        guard let image = await page.fullImage(from: context.model.source) else { return }
        let info = info(context, pages: [page])
        ImageExport.share(image, name: ImageExport.fileName(info.title, suffix: "\(info.chapter) p\(page.index + 1)"))
    }

    /// Makes the page the series' cover (J2K's "Set as cover"), with a toast either way.
    func setCover(_ page: ReaderPage, _ context: ReaderCaptureContext) async {
        let model = context.model
        guard let manga = model.manga else { return }
        guard let data = await page.imageData(from: model.source) else {
            model.toast = "The page could not be read"
            return
        }
        do {
            try CustomCovers.shared.setCover(data, for: manga)
            model.toast = "Cover updated"
        } catch {
            model.toast = error.localizedDescription
        }
    }

    func save(_ page: ReaderPage, _ context: ReaderCaptureContext) async {
        guard let image = await page.fullImage(from: context.model.source) else { return }
        do {
            try await ImageExport.saveToPhotos(image)
            context.model.toast = "Saved to Photos"
        } catch {
            context.model.toast = error.localizedDescription
        }
    }

    // MARK: Pieces

    struct Region {
        let pages: [ReaderPage]
        let heights: [CGFloat]
        let gap: CGFloat
        let selection: StripSelection
    }

    /// The current chapter's pages and the part of them on screen: in the long strip, from the
    /// current item's frame; in paged modes (or for a given page), the whole page.
    private func region(_ context: ReaderCaptureContext, from page: ReaderPage? = nil) -> Region? {
        let model = context.model
        if page == nil, model.readingMode.isWebtoon {
            let pages = Self.chapterPages(model)
            guard let current = context.scroller.current,
                  let index = pages.firstIndex(where: { $0.id == current.id }) else { return nil }
            let frame = current.frame
            let width = frame.width * (1 - 2 * CGFloat(context.sidePadding) / 100)
            let heights = pages.enumerated().map { offset, page in
                offset == index ? frame.height : page.aspectRatio.map { width / $0 } ?? width * 1.4
            }
            let gap = context.gap
            let viewport = context.scroller.scrollView?.bounds.height ?? frame.height
            let selection = Self.visibleSelection(
                current: index,
                frameTop: frame.minY,
                viewport: viewport,
                layout: StripLayout(heights: heights, gap: gap)
            )
            return Region(pages: pages, heights: heights, gap: gap, selection: selection)
        }
        guard let page = page ?? context.currentPage else { return nil }
        if model.readingMode.isWebtoon {
            // From a long-pressed page: the strip, starting at that page.
            let pages = Self.chapterPages(model)
            if let index = pages.firstIndex(where: { $0.id == page.id }) {
                let heights = pages.map { page in page.aspectRatio.map { 1 / $0 } ?? 1.4 }
                return Region(
                    pages: pages,
                    heights: heights,
                    gap: 0,
                    selection: StripSelection(
                        top: StripAnchor(page: index, fraction: 0),
                        bottom: StripAnchor(page: index, fraction: 1)
                    )
                )
            }
        }
        return Region(
            pages: [page],
            heights: [page.aspectRatio.map { 1 / $0 } ?? 1.4],
            gap: 0,
            selection: StripSelection(top: StripAnchor(page: 0, fraction: 0), bottom: StripAnchor(page: 0, fraction: 1))
        )
    }

    /// The part of the strip on screen: the screen's top is `frameTop` above the current item's
    /// top (negative when the item starts above the screen), and the screen is `viewport` tall.
    nonisolated static func visibleSelection(
        current: Int,
        frameTop: CGFloat,
        viewport: CGFloat,
        layout: StripLayout
    ) -> StripSelection {
        let top = layout.top(of: current) - frameTop
        return layout.selection(from: top, to: top + viewport)
    }

    static func page(id: String?, in model: ReaderModel) -> ReaderPage? {
        model.items.lazy.compactMap { item -> ReaderPage? in
            if case let .page(page) = item, page.id == id {
                return page
            }
            return nil
        }.first
    }

    static func chapterPages(_ model: ReaderModel) -> [ReaderPage] {
        let chapterID = model.currentChapter?.id
        return model.items.compactMap { item in
            if case let .page(page) = item, page.chapterID == chapterID {
                return page
            }
            return nil
        }
    }

    private func info(_ context: ReaderCaptureContext, plan: StitchPlan? = nil, pages: [ReaderPage] = []) -> ShotInfo {
        let model = context.model
        let shown = plan?.slices.map(\.page) ?? Array(pages.indices)
        let numbers = shown.compactMap { pages.indices.contains($0) ? pages[$0].index + 1 : nil }
        return ShotInfo(
            title: model.manga?.title ?? "",
            chapter: model.currentChapter?.name ?? "",
            pages: numbers.min().map {
                ShotInfo.pagesLabel(first: $0, last: numbers.max() ?? $0, total: model.currentPageCount)
            } ?? "",
            source: model.sourceName,
            coverURL: model.manga?.coverURL,
            referer: model.manga.flatMap { context.app.referer(sourceID: $0.source) },
            series: model.manga.map { manga in
                let chapter = model.currentChapter
                return ShotSeries(
                    sourceID: manga.source,
                    mangaURL: manga.url,
                    title: manga.title,
                    sourceName: model.sourceName,
                    chapterName: chapter?.name ?? "",
                    chapterNumber: chapter.flatMap { $0.chapterNumber >= 0 ? $0.chapterNumber : nil },
                    genre: manga.genre
                )
            }
        )
    }
}

/// Stitching reader pages into one image.
@MainActor
enum ReaderShot {
    /// The selected stretch of `pages` as one image, at most `StitchPlan.maxWidth` wide.
    static func stitch(
        pages: [ReaderPage],
        selection: StripSelection,
        source: (any Source)?
    ) async -> (image: UIImage, plan: StitchPlan)? {
        // Pages never loaded have no size yet; read them first so the plan covers them.
        for index in selection.pages where pages.indices.contains(index) && pages[index].pixelSize == nil {
            _ = await pages[index].fullImage(from: source)
        }
        guard let plan = StitchPlan.make(selection: selection, pixelSizes: pages.map(\.pixelSize)),
              let image = await ImageStitcher.render(plan, image: { await pages[$0].fullImage(from: source) })
        else { return nil }
        return (image, plan)
    }
}

/// The reader menu's screenshot button: a long screenshot over the strip, a stylised one of the
/// screen, or the page as is. The menu hides first, so none of the reader's controls show.
struct ReaderCaptureMenu: View {
    let capture: ReaderCapture
    let context: ReaderCaptureContext
    let hideMenu: () -> Void

    var body: some View {
        Menu {
            Button("Long screenshot", systemImage: "rectangle.portrait.arrowtriangle.2.outward") {
                hideMenu()
                capture.startLongCapture(context)
            }
            Button("Stylised screenshot", systemImage: "sparkles.rectangle.stack") {
                hideMenu()
                Task { await capture.styliseVisible(context) }
            }
            if let action = Social.features?.captureAction {
                Button(action.title, systemImage: action.systemImage) {
                    hideMenu()
                    Task { await capture.makeCard(context) }
                }
            }
            if let page = context.currentPage {
                Section {
                    Button("Select text", systemImage: "text.viewfinder") { capture.liveText = page }
                    Button("Share page", systemImage: "square.and.arrow.up") {
                        Task { await capture.share(page, context) }
                    }
                    Button("Save page to Photos", systemImage: "arrow.down.to.line") {
                        Task { await capture.save(page, context) }
                    }
                }
            }
        } label: {
            ReaderControlIcon(systemImage: "camera.viewfinder")
        }
        .accessibilityLabel("Capture")
        .accessibilityShowsLargeContentViewer {
            Label("Capture", systemImage: "camera.viewfinder")
        }
    }
}

/// The reader's screenshot screens and J2K's long tap page actions, over the reader.
struct ReaderCaptureLayer: ViewModifier {
    @Bindable var capture: ReaderCapture
    @Bindable var model: ReaderModel
    let context: ReaderCaptureContext

    @AppStorage(ReaderCapture.longTapKey) private var longTap = true

    private var pageActionsShown: Binding<Bool> {
        Binding(get: { model.pressedPage != nil }, set: {
            if !$0 {
                model.pressedPage = nil
            }
        })
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: model.pressedPage?.id) {
                if !longTap {
                    model.pressedPage = nil
                }
            }
            .haptic(.press, trigger: model.pressedPage?.id) {
                longTap && model.pressedPage != nil
            }
            .overlay {
                if let request = capture.longCapture {
                    LongCaptureView(request: request, source: model.source) {
                        withAnimation(.easeInOut(duration: 0.25)) { capture.longCapture = nil }
                    }
                    .transition(.opacity)
                }
            }
            .overlay {
                if capture.working {
                    ProgressView().controlSize(.large).tint(.white)
                        .accessibilityLabel("Making the screenshot")
                        .frame(width: 84, height: 84)
                        .readerBar()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: capture.longCapture?.id)
            .animation(.easeInOut(duration: 0.2), value: capture.working)
            .readerLiveText(capture, source: model.source)
            .sheet(item: $capture.stylised) { request in
                StylisedShotSheet(request: request).presentationDetents([.large])
            }
            .socialSheet($capture.socialSheet)
            .background {
                // The page menu reads the same in every theme and accent: label-coloured actions, not the
                // accent tint, which can vanish on the translucent menu over a bright page.
                Color.clear
                    .confirmationDialog(
                        model.pressedPage.map { "Page \($0.index + 1)" } ?? "",
                        isPresented: pageActionsShown,
                        titleVisibility: .visible,
                        presenting: model.pressedPage,
                        actions: pageActions
                    )
                    .tint(Color(uiColor: .label))
            }
    }

    /// J2K's long tap actions for a page.
    @ViewBuilder
    private func pageActions(_ page: ReaderPage) -> some View {
        Button("Select text") { capture.liveText = page }
        Button("Bookmark page") { model.bookmarkingPage = page }
        Button("Share page") { Task { await capture.share(page, context) } }
        Button("Save to Photos") { Task { await capture.save(page, context) } }
        Button("Set as cover") { Task { await capture.setCover(page, context) } }
        Button("Stylised screenshot") { Task { await capture.styliseVisible(context, page: page) } }
        if let action = Social.features?.captureAction {
            Button(action.title) { Task { await capture.makeCard(context, page: page) } }
        }
        Button(model.readingMode.isWebtoon ? "Long screenshot from here" : "Capture part of the page") {
            capture.startLongCapture(context, from: page)
        }
    }
}
