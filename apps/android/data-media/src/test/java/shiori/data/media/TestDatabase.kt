package shiori.data.media

import app.cash.sqldelight.async.coroutines.awaitCreate
import app.cash.sqldelight.driver.jdbc.sqlite.JdbcSqliteDriver
import java.util.Properties

internal suspend fun inMemoryMediaDatabase(): MediaDatabase {
    val driver = JdbcSqliteDriver(JdbcSqliteDriver.IN_MEMORY, Properties().apply { put("foreign_keys", "true") })
    MediaDatabase.Schema.awaitCreate(driver)
    return MediaDatabase(driver)
}
