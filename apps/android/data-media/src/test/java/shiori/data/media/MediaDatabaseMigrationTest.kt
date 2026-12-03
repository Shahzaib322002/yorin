package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitCreate
import app.cash.sqldelight.async.coroutines.awaitMigrate
import app.cash.sqldelight.db.QueryResult
import app.cash.sqldelight.db.SqlDriver
import app.cash.sqldelight.driver.jdbc.sqlite.JdbcSqliteDriver
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Test
import java.io.File

class MediaDatabaseMigrationTest {

    @Test
    fun `schema is at version 2`() {
        MediaDatabase.Schema.version shouldBe 2L
    }

    @Test
    fun `a new database has every media table`() = runTest {
        val driver = JdbcSqliteDriver(JdbcSqliteDriver.IN_MEMORY)
        MediaDatabase.Schema.awaitCreate(driver)

        driver.tables() shouldContainExactlyInAnyOrder listOf(
            "media",
            "media_external_id",
            "media_episode",
            "media_history",
            "media_category",
            "media_categories",
            "media_track",
            "stremio_addon",
            "media_source_repo",
            "media_mapping",
            "title_alias",
        )
    }

    @Test
    fun `the pinned version 1 schema migrated to the current version equals a new database`() = runTest {
        val pinned = File("src/main/sqldelight/databases/1.db")
        val copy = File.createTempFile("media", ".db").apply { deleteOnExit() }
        pinned.copyTo(copy, overwrite = true)
        val migrated = JdbcSqliteDriver("jdbc:sqlite:${copy.absolutePath}")
        MediaDatabase.Schema.awaitMigrate(migrated, 1, MediaDatabase.Schema.version)

        val fresh = JdbcSqliteDriver(JdbcSqliteDriver.IN_MEMORY)
        MediaDatabase.Schema.awaitCreate(fresh)

        migrated.schema() shouldBe fresh.schema()
    }

    private fun SqlDriver.tables(): List<String> = query(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
    )

    private fun SqlDriver.schema(): List<String> = query(
        "SELECT type || ' ' || name || ' ' || coalesce(sql, '') FROM sqlite_master " +
            "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name",
    )

    private fun SqlDriver.query(sql: String): List<String> = executeQuery(
        identifier = null,
        sql = sql,
        mapper = { cursor ->
            QueryResult.Value(
                buildList {
                    while (cursor.next().value) add(cursor.getString(0)!!)
                },
            )
        },
        parameters = 0,
    ).value
}
