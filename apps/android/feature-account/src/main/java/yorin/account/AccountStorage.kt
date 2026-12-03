package yorin.account

import android.content.Context
import androidx.sqlite.SQLiteConnection
import androidx.sqlite.SQLiteDriver
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import com.eygraber.sqldelight.androidx.driver.AndroidxSqliteConfiguration
import com.eygraber.sqldelight.androidx.driver.AndroidxSqliteConnectionFactory
import com.eygraber.sqldelight.androidx.driver.AndroidxSqliteDatabaseType
import com.eygraber.sqldelight.androidx.driver.AndroidxSqliteDriver
import com.eygraber.sqldelight.androidx.driver.FileProvider
import yorin.account.db.AccountDatabase

object AccountStorage {
    /** `account.db`: the cloud mirror and the change stamps, apart from the manga and media databases. */
    fun open(context: Context): SyncStore {
        val driver = AndroidxSqliteDriver(
            connectionFactory = object : AndroidxSqliteConnectionFactory {
                override val driver: SQLiteDriver = BundledSQLiteDriver()

                override fun createConnection(name: String): SQLiteConnection = driver.open(name)
            },
            databaseType = AndroidxSqliteDatabaseType.FileProvider(context, "account.db"),
            schema = AccountDatabase.Schema,
            configuration = AndroidxSqliteConfiguration(),
        )
        return SyncStore(AccountDatabase(driver))
    }
}
