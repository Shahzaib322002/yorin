import MangaCore
import MangaData
import SwiftUI

/// What the Minimal overlay's buttons and shortcuts do, on the reader's existing actions.
extension ReaderModel {
    /// Whether pages are cropped now, as the series or the defaults say.
    var cropBordersOn: Bool {
        ReaderSettings.shared.display(for: seriesFlags, mode: readingMode).cropBorders
    }

    /// Crop borders on or off, as the quick settings' chip: the series' own setting when it has
    /// one, else the default for the reading mode.
    func toggleCropBorders(app: AppModel, preferences: AppPreferences) async {
        let on = !cropBordersOn
        let settings = ReaderSettings.shared
        if seriesFlags.isCustomized {
            var flags = seriesFlags
            flags.cropBorders = on
            await setSeriesFlags(flags, app: app, preferences: preferences)
        } else if readingMode.isWebtoon {
            settings.cropBordersWebtoon = on
        } else {
            settings.cropBorders = on
        }
        toast = on ? "Crop borders on" : "Crop borders off"
    }

    /// Whether the series is read with a rotation lock.
    var rotationLocked: Bool {
        switch ReaderSettings.shared.orientation(for: seriesFlags) {
        case .lockedPortrait, .lockedLandscape, .lockedCurrent: true
        default: false
        }
    }

    /// Locks the screen as held now, or frees it, for this series.
    func toggleRotationLock(app: AppModel, preferences: AppPreferences) async {
        var flags = seriesFlags
        flags.orientation = rotationLocked ? .free : .lockedCurrent
        await setSeriesFlags(flags, app: app, preferences: preferences)
        toast = rotationLocked ? "Rotation locked" : "Rotation unlocked"
    }

    /// Bookmarks or unbookmarks the open chapter, as the chapter list does.
    func toggleChapterBookmark(app: AppModel) async {
        guard let chapter = currentChapter else { return }
        await toggleBookmark(chapter, app: app)
        toast = currentChapter?.bookmark == true ? "Chapter bookmarked" : "Chapter bookmark removed"
    }
}

/// How a button under Minimal's gear looks.
struct MinimalButtonLook {
    let image: String
    let label: String
    let highlighted: Bool
}

/// What the shortcuts menu shows: its list, or the choices of an action that needs one.
enum ShortcutsPage {
    case main
    case readingMode
    case sleepTimer
}

extension ReaderView {
    /// Whether `action` applies now (the long screenshot only in the long strip, page actions
    /// only with a page on screen).
    func shortcutAvailable(_ action: ReaderShortcutAction) -> Bool {
        action.isAvailable(longStrip: model.readingMode.isWebtoon, hasPage: visiblePage != nil)
    }

    /// How a button under Minimal's gear looks now, or nil when it does not apply (hidden).
    func minimalButtonLook(_ button: ReaderMinimalButton) -> MinimalButtonLook? {
        guard button.isAvailable(longStrip: model.readingMode.isWebtoon, hasPage: visiblePage != nil) else {
            return nil
        }
        switch button {
        case .rotationLock:
            guard OrientationLock.isSupported else { return nil }
            let on = model.rotationLocked
            return .init(
                image: on ? "lock.rotation" : "lock.open.rotation",
                label: on ? "Unlock rotation" : "Lock rotation",
                highlighted: on
            )
        case .cropBorders:
            let on = model.cropBordersOn
            return .init(image: "crop", label: on ? "Crop borders, on" : "Crop borders, off", highlighted: on)
        case .bookmarkChapter:
            let on = model.currentChapter?.bookmark ?? false
            return .init(
                image: on ? "bookmark.fill" : "bookmark",
                label: on ? "Remove chapter bookmark" : "Bookmark chapter",
                highlighted: on
            )
        case .bookmarkPage:
            let on = visiblePage.flatMap { PageBookmarkLayer.existing($0, model: model) } != nil
            return .init(
                image: on ? "bookmark.square.fill" : "bookmark.square",
                label: on ? "Remove page bookmark" : "Bookmark page",
                highlighted: on
            )
        case .autoScroll:
            let on = autoScroll.isRunning
            return .init(
                image: on ? "pause.fill" : "play.fill",
                label: on ? "Pause auto-scroll" : "Auto-scroll",
                highlighted: on
            )
        case .sleepTimer:
            return .init(image: "moon.zzz", label: "Sleep timer", highlighted: sleepTimer.state.isOn)
        default:
            guard let action = button.shortcutAction else { return nil }
            return .init(image: action.systemImage, label: action.title, highlighted: false)
        }
    }

    /// Runs a button under Minimal's gear.
    func runMinimalButton(_ button: ReaderMinimalButton) {
        switch button {
        case .rotationLock:
            Haptics.play(.toggle)
            Task { await model.toggleRotationLock(app: app, preferences: preferences) }
        case .bookmarkChapter:
            Haptics.play(.toggle)
            Task { await model.toggleChapterBookmark(app: app) }
        default:
            if let action = button.shortcutAction {
                if action == .cropBorders {
                    Haptics.play(.toggle)
                }
                runShortcut(action)
            }
        }
    }

    // swiftlint:disable cyclomatic_complexity
    /// Runs a shortcut action on the reader's existing features.
    func runShortcut(_ action: ReaderShortcutAction) {
        guard shortcutAvailable(action) else {
            showingShortcuts = false
            return
        }
        // The choices of these two are asked in the shortcuts menu itself.
        if action == .readingMode || action == .sleepTimer {
            shortcutsPage = action == .readingMode ? .readingMode : .sleepTimer
            withAnimation(menuAnimation) { showingShortcuts = true }
            return
        }
        showingShortcuts = false
        let page = visiblePage
        switch action {
        case .none, .readingMode, .sleepTimer:
            break
        case .stylisedScreenshot:
            setMenu(false, force: true)
            Task { await capture.styliseVisible(captureContext) }
        case .longScreenshot:
            setMenu(false, force: true)
            capture.startLongCapture(captureContext)
        case .autoScroll:
            toggleAutoScroll()
        case .selectText:
            capture.liveText = page
        case .savePage:
            guard let page else { return }
            Task { await capture.save(page, captureContext) }
        case .sharePage:
            guard let page else { return }
            Task { await capture.share(page, captureContext) }
        case .nextChapter:
            adjacentChapter(1)
        case .previousChapter:
            adjacentChapter(-1)
        case .bookmarkPage:
            guard let page else { return }
            Haptics.play(.toggle)
            if let existing = PageBookmarkLayer.existing(page, model: model) {
                PersonalStore.shared.removeBookmark(id: existing.id)
                model.toast = "Page bookmark removed"
            } else {
                model.bookmarkingPage = page
            }
        case .cropBorders:
            Task { await model.toggleCropBorders(app: app, preferences: preferences) }
        case .chapters:
            showingChapters = true
        }
    }

    // swiftlint:enable cyclomatic_complexity

    private func adjacentChapter(_ step: Int) {
        guard let current = model.navigationChapter,
              let target = step > 0 ? model.next(after: current) : model.previous(before: current)
        else {
            model.toast = step > 0 ? "No next chapter" : "No previous chapter"
            return
        }
        Haptics.play(.toggle)
        Task { await model.open(target, app: app) }
    }
}
