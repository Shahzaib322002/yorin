package mihon.core.migration.migrations

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.ContributesIntoSet
import dev.zacsweers.metro.Inject
import mihon.core.migration.Migration
import mihon.core.migration.MigrationContext
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.domain.library.service.LibraryPreferences

/** "English titles in More like this" became the one "English titles" switch; it stays on for whoever had it on. */
@Inject
@ContributesIntoSet(AppScope::class)
class EnglishTitlesMigration(
    private val preferenceStore: PreferenceStore,
    private val libraryPreferences: LibraryPreferences,
) : Migration {
    override val version: Float = Migration.ALWAYS

    override suspend fun invoke(migrationContext: MigrationContext): Boolean {
        val old = preferenceStore.getBoolean("details_more_like_this_english", false)
        if (!old.isSet()) return true
        if (old.get()) libraryPreferences.englishTitles.set(true)
        old.delete()
        return true
    }
}
