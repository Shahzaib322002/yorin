import SwiftUI

/// What the reader changes outside itself while open, and puts back: the screen brightness, the
/// rotation lock and auto-scroll. Time with the app away or the phone locked isn't counted as
/// reading (J2K pauses on onPause), and auto-scroll stops then too.
struct ReaderSession: ViewModifier {
    let model: ReaderModel
    let app: AppModel
    let autoScroll: ReaderAutoScroll

    @Environment(\.scenePhase) private var scenePhase

    private var filters: ReaderFilterConfig {
        ReaderSettings.shared.filters(for: model.mangaID)
    }

    private var orientation: ReaderOrientation {
        ReaderSettings.shared.orientation(for: model.seriesFlags)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { old, phase in
                if phase == .active {
                    ScreenBrightness.apply(filters)
                    OrientationLock.apply(orientation)
                    model.resumeReadingClock()
                } else {
                    ScreenBrightness.restore()
                    autoScroll.pause()
                    if old == .active {
                        model.pauseReadingClock()
                        Task { await model.finishReading(app: app) }
                    }
                }
            }
            // J2K's custom brightness, with the user's own put back when leaving.
            .onChange(of: filters) { ScreenBrightness.apply(filters) }
            .onChange(of: orientation, initial: true) { OrientationLock.apply(orientation) }
            // Another chapter opened from scratch, or another viewer: auto-scroll stops.
            .onChange(of: model.items.first?.id) { autoScroll.pause() }
            .onChange(of: model.readingMode) { autoScroll.pause() }
            .onChange(of: model.pressedPage != nil) { _, pressed in
                if pressed {
                    autoScroll.pause()
                }
            }
            .onChange(of: model.currentPageIndex) { autoScroll.pageShown() }
            .onAppear {
                ScreenBrightness.apply(filters)
                let model = model
                autoScroll.mangaID = model.mangaID
                Task { await ReadingPaceStore.shared.refresh(database: app.database) }
                autoScroll.moreToCome = { Self.moreToCome(in: model) }
            }
            .onDisappear {
                ScreenBrightness.restore()
                OrientationLock.restore()
                autoScroll.pause()
            }
    }

    /// At the end of the strip: whether a next chapter is still to be added (loading, or about to
    /// be), rather than the last chapter or one that failed to load.
    private static func moreToCome(in model: ReaderModel) -> Bool {
        guard case let .transition(_, next)? = model.items.last, let id = next?.id else { return false }
        return model.chapterErrors[id] == nil
    }
}
