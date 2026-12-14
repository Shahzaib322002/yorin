import Foundation
import MangaData
import YorinAccount

/// The manga source repos in backups (`ShioriExtras.mangaRepos`): the JavaScript repositories in `AppPreferences`
/// and the Aidoku source lists. A restore adds the ones missing here and never removes any.
@MainActor
enum MangaRepoBackup {
    /// The kinds this app runs; others in a backup are skipped.
    static let runs: Set<String> = [BackupMangaSourceRepo.Kind.yorinJS, BackupMangaSourceRepo.Kind.aidoku]

    static func current(defaults: UserDefaults = .standard) -> [BackupMangaSourceRepo] {
        typealias Kind = BackupMangaSourceRepo.Kind
        let javaScript = defaults.stringArray(forKey: AppPreferences.Keys.extensionRepositories) ?? []
        return javaScript.map { BackupMangaSourceRepo(url: $0, kind: Kind.yorinJS) }
            + AidokuSourceLists.shared.urls.map { BackupMangaSourceRepo(url: $0, kind: Kind.aidoku) }
    }

    /// Adds the backup's repos that aren't here yet (one address is one repo, by the setup URL normalisation).
    @discardableResult
    static func restore(_ repos: [BackupMangaSourceRepo], preferences: AppPreferences, app: AppModel) async -> Int {
        let lists = AidokuSourceLists.shared
        let local = preferences.extensionRepositories.map { (url: $0, kind: BackupMangaSourceRepo.Kind.yorinJS) }
            + lists.urls.map { (url: $0, kind: BackupMangaSourceRepo.Kind.aidoku) }
        let added = BackupMangaSourceRepo.toRestore(repos, local: local, runs: runs) {
            SetupURL.normalize($0) ?? $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for repo in added {
            switch repo.kind {
            case BackupMangaSourceRepo.Kind.yorinJS: preferences.extensionRepositories.append(repo.url)
            case BackupMangaSourceRepo.Kind.aidoku: lists.urls.append(repo.url)
            default: break
            }
        }
        if !added.isEmpty {
            // The same refresh the Sources pages do, so the new repos and lists list their sources at once.
            await SourcesPageModel.shared.load(app: app, preferences: preferences, reload: true)
        }
        return added.count
    }
}
