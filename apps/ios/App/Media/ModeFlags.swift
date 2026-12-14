/// The four switches of Settings › Modes as the flags behind them: the "Anime, Movies & TV" feature switch, the
/// Books switch and the hidden modes. Pure, so the mapping is tested without the store.
///
/// - Manga is on while it is not hidden.
/// - Anime and Movies & TV are on while the media feature is on and they are not hidden.
/// - Books is on while its feature switch is on.
/// - One mode always stays on.
struct ModeFlags: Equatable {
    var media: Bool
    var novels: Bool
    var hidden: Set<MediaMode>

    func isOn(_ mode: MediaMode) -> Bool {
        switch mode {
        case .manga: !hidden.contains(.manga)
        case .anime, .moviesTV: media && !hidden.contains(mode)
        case .novels: novels && !hidden.contains(.novels)
        }
    }

    /// Either media mode is on.
    var isMediaOn: Bool {
        isOn(.anime) || isOn(.moviesTV)
    }

    var onModes: [MediaMode] {
        MediaMode.allCases.filter(isOn)
    }

    /// The "Anime, Movies & TV" feature switch (What's new, the media showcase): on turns both modes on, off turns
    /// both off. Nil when that would leave no mode on.
    func settingMedia(on: Bool) -> ModeFlags? {
        guard on || MediaMode.allCases.contains(where: { !$0.isMedia && isOn($0) }) else { return nil }
        var next = self
        next.media = on
        if on {
            next.hidden.subtract([.anime, .moviesTV])
        }
        return next
    }

    /// The flags with leftovers of the old "Show in the chip" list resolved, so the four switches show exactly what
    /// is visible: Books hidden counts as off; the feature on with both of its modes hidden counts as off; and
    /// Manga comes back when nothing else is on.
    var normalized: ModeFlags {
        var next = self
        if next.novels, next.hidden.contains(.novels) {
            next.novels = false
            next.hidden.remove(.novels)
        }
        if next.media, !next.isOn(.anime), !next.isOn(.moviesTV) {
            next.media = false
        }
        if next.onModes.isEmpty {
            next.hidden.remove(.manga)
        }
        return next
    }

    /// False for the last switch that is on.
    func canTurnOff(_ mode: MediaMode) -> Bool {
        !isOn(mode) || onModes.count > 1
    }

    /// The flags after switching `mode`, or nil when that would leave no mode on. Nothing is deleted: a mode that
    /// is turned off only stops showing.
    func setting(_ mode: MediaMode, on: Bool) -> ModeFlags? {
        guard isOn(mode) != on else { return self }
        guard on || canTurnOff(mode) else { return nil }
        var next = self
        switch mode {
        case .manga:
            if on {
                next.hidden.remove(.manga)
            } else {
                next.hidden.insert(.manga)
            }
        case .novels:
            next.novels = on
            if on {
                next.hidden.remove(.novels)
            }
        case .anime, .moviesTV:
            let other: MediaMode = mode == .anime ? .moviesTV : .anime
            if on {
                // Turning the feature on for one leaves the other as it was off.
                if !next.media {
                    next.hidden.insert(other)
                }
                next.media = true
                next.hidden.remove(mode)
            } else {
                next.hidden.insert(mode)
                // Both off: the feature switch goes off with them.
                if !next.isOn(other) {
                    next.media = false
                }
            }
        }
        return next
    }
}
