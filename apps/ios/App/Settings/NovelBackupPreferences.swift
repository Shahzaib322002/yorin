import Foundation
import MangaData

/// Whether backups carry novels, and whether a novel's every chapter goes in (otherwise only chapters with state).
enum NovelBackupPreferences {
    static let includeKey = "backup_include_novels"
    static let fullChaptersKey = "backup_full_novel_chapters"
    static let restoreKey = "restore_include_novels"

    @MainActor
    static func options(app: AppModel, defaults: UserDefaults = .standard) -> MediaBackupOptions {
        MediaBackupOptions(
            settings: NovelReaderSettingsStore.backupSettings(),
            includeNovels: defaults.object(forKey: includeKey) as? Bool ?? true,
            fullChapterLists: defaults.bool(forKey: fullChaptersKey),
            novelSourceNames: Dictionary(
                app.novels.installed.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }
            ),
            queue: PersonalStore.shared.backupQueue(),
            mangaRepos: MangaRepoBackup.current(defaults: defaults)
        )
    }

    static func restoresNovels(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: restoreKey) as? Bool ?? true
    }
}
