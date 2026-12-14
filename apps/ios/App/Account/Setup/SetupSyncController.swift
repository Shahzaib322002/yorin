import Foundation
import MangaData
import Observation
import YorinAccount

/// What other screens read about setup sync: the counts, and a way to open the sheet. The Sources page's
/// "From your account" row reads this (through `SourcesAccountSetup`, see `SetupSyncSourcesSlot`).
@MainActor
@Observable
final class SetupSyncStatus {
    /// Items on this device, and everything the account wants on it.
    private(set) var ready = 0
    private(set) var total = 0
    private(set) var needsYou = 0
    private(set) var failed = 0
    /// Items this device can't run (kept in the account for the ones that can).
    private(set) var notOnThisDevice = 0
    /// When the account's setup last changed this device.
    private(set) var lastChange: Date?

    /// Whether anything is in the account for this device to show.
    var hasAny: Bool {
        total > 0 || notOnThisDevice > 0
    }

    /// "14 of 17 set up · 2 need you".
    var subtitle: String {
        var parts = ["\(ready) of \(total) set up"]
        if needsYou > 0 {
            parts.append("\(needsYou) need\(needsYou == 1 ? "s" : "") you")
        }
        if failed > 0 {
            parts.append("\(failed) failed")
        }
        return parts.joined(separator: " · ")
    }

    /// Opens "Set up from your account".
    @ObservationIgnored var openSheet: @MainActor () -> Void = {}

    func update(_ overview: SetupOverview) {
        ready = overview.ready
        total = overview.total
        needsYou = overview.needsYou.count
        failed = overview.failed.count
        notOnThisDevice = overview.unavailable.count
        lastChange = overview.lastChange.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
}

/// Setup sync on this device (`docs/setup-sync.md`): the setting, the mirror of the account's setup rows, the last
/// plan result for the sheet, and the notice after a sync that set something up.
@MainActor
@Observable
final class SetupSyncController {
    enum Keys {
        static let enabled = "yorin_setup_sync_enabled"
        /// "Don't set up here": this device only, never synced, not in backups.
        static let skipped = "yorin_setup_skipped_keys"
    }

    /// Settings › Account › Sources and extensions. On by default; off, the device neither pushes nor applies setup
    /// rows.
    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled) }
    }

    /// Keys the user chose not to set up on this device.
    private(set) var skipped: Set<String>

    let status = SetupSyncStatus()
    private(set) var overview = SetupOverview()
    var isSheetOpen = false

    @ObservationIgnored let mirror: SetupMirror
    /// The app's preferences (pins, hidden sources, languages, repos); set once at launch.
    @ObservationIgnored var preferences: AppPreferences?
    /// Keys whose Retry is running: the plan looks at them even though they were looked at before.
    @ObservationIgnored private(set) var retrying = Set<String>()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var device: AppSetupDevice?

    init(defaults: UserDefaults = .standard, mirrorURL: URL? = SetupSyncController.defaultMirrorURL()) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        skipped = Set(defaults.stringArray(forKey: Keys.skipped) ?? [])
        mirror = SetupMirror(url: mirrorURL)
        status.openSheet = { [weak self] in self?.isSheetOpen = true }
    }

    static func defaultMirrorURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Yorin", isDirectory: true)
            .appendingPathComponent("setup-mirror.json")
    }

    private func device(for app: AppModel) -> AppSetupDevice {
        if let device {
            return device
        }
        let made = AppSetupDevice(app: app)
        device = made
        return made
    }

    /// The setup half of a sync, or nil while the setting is off.
    func hooks(app: AppModel) -> SetupSyncHooks? {
        guard enabled, preferences != nil else { return nil }
        return SetupSyncHooks(mirror: mirror, device: device(for: app))
    }

    /// Reads the mirror into what the screens show.
    func refresh() async {
        let snapshot = await mirror.entries
        // A skipped row that was deleted or is gone has nothing left to skip.
        let kept = await mirror.prunedSkips(skipped)
        if kept != skipped {
            skipped = kept
            defaults.set(skipped.sorted(), forKey: Keys.skipped)
        }
        let last = await mirror.lastChange
        overview = SetupOverview.build(snapshot, lastChange: last, skipped: skipped)
        status.update(overview)
    }

    /// After a sync: the overview, and a notice when the sync set something up here.
    func synced(_ report: SetupSyncReport?, app: AppModel) async {
        if let report, report.changedDevice {
            await mirror.setLastChange(Date().millis)
        }
        await refresh()
        guard let report, report.changedDevice, !isSheetOpen else { return }
        var message = "Set up \(overview.ready) of \(overview.total) from your account"
        var detail: [String] = []
        if !overview.needsYou.isEmpty {
            detail.append("\(overview.needsYou.count) need\(overview.needsYou.count == 1 ? "s" : "") you")
        }
        if !overview.failed.isEmpty {
            detail.append("\(overview.failed.count) failed")
        }
        if !detail.isEmpty {
            message += "\n" + detail.joined(separator: " · ")
        }
        app.mediaTracking.toasts.show(message, style: .success, actionTitle: "View") { [weak self] in
            self?.isSheetOpen = true
        }
    }

    /// "Don't set up here": the row leaves the groups and the counts, and is never retried, until undone.
    func skip(_ key: String) async {
        skipped.insert(key)
        defaults.set(skipped.sorted(), forKey: Keys.skipped)
        await refresh()
    }

    /// "Set up here": the row goes back to its group. With setup sync on, just that row (and what depends on it, for
    /// a repository) is looked at again; with it off, nothing is installed.
    func unskip(_ key: String, app: AppModel) async {
        skipped.remove(key)
        defaults.set(skipped.sorted(), forKey: Keys.skipped)
        guard enabled, preferences != nil else {
            await refresh()
            return
        }
        let keys = await mirror.keysWithDependents(key)
        retrying.formUnion(keys)
        _ = await device(for: app).apply(mirror: mirror, only: keys)
        retrying.subtract(keys)
        await refresh()
    }

    /// Retry on a failed row: plans it again and carries it out.
    func retry(_ key: String, app: AppModel) async {
        retrying.insert(key)
        _ = await device(for: app).apply(mirror: mirror)
        retrying.remove(key)
        await refresh()
    }

    /// Looks at the rows waiting on the user or a source again (after the user added a link or signed in), without
    /// a sync.
    func reevaluate(app: AppModel) async {
        guard enabled, preferences != nil else { return }
        _ = await device(for: app).apply(mirror: mirror)
        await refresh()
    }

    /// The sheet was shown: "Not on this device" is folded from now on.
    func noticedUnavailable() async {
        await mirror.markNoticed()
        await refresh()
    }

    /// Sign-out: the mirror belongs to the account.
    func forget() async {
        await mirror.forget()
        overview = SetupOverview()
        status.update(overview)
    }
}
