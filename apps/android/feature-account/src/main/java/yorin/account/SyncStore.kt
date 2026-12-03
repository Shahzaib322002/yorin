package yorin.account

import app.cash.sqldelight.async.coroutines.awaitAsList
import app.cash.sqldelight.async.coroutines.awaitAsOne
import app.cash.sqldelight.async.coroutines.awaitAsOneOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import yorin.account.db.AccountDatabase

/** A mirror row: what the server holds. */
data class CloudRow(val row: SyncRow, val applied: Boolean)

data class Stamp(val fingerprint: String, val stamp: Long)

data class Counts(val library: Long = 0, val progress: Long = 0, val categories: Long = 0)

/** The mirror of the cloud, this device's change stamps and the sync's own state, in `account.db`. */
class SyncStore(private val db: AccountDatabase) {

    private val q get() = db.cloudQueries

    suspend fun meta(key: String): String? = q.metaGet(key).awaitAsOneOrNull()

    suspend fun metaLong(key: String): Long = meta(key)?.toLongOrNull() ?: 0

    suspend fun setMeta(key: String, value: String) = q.metaSet(key, value)

    /** Sign-out, or another account: forget the cursor, the mirror, the stamps and the account. Local data stays. */
    suspend fun forget() {
        db.transaction {
            q.clearCloud()
            q.clearStamps()
            q.clearMeta()
        }
    }

    /** Makes the store belong to [userId], clearing another account's. */
    suspend fun bindUser(userId: String) {
        if (meta(META_USER) != userId) {
            forget()
            setMeta(META_USER, userId)
        }
    }

    suspend fun mirror(table: SyncTable): Map<String, CloudRow> =
        q.cloudRows(table.wire).awaitAsList().associate { r ->
            r.key to CloudRow(
                SyncRow(
                    table = table,
                    key = r.key,
                    kind = r.kind,
                    data = runCatching { Json.parseToJsonElement(r.data_) as? JsonObject }.getOrNull()
                        ?: JsonObject(emptyMap()),
                    updatedAt = r.updated_at,
                    deleted = r.deleted,
                ),
                r.applied,
            )
        }

    /** The mirror's item and progress keys. */
    suspend fun cloudKeys(): Set<String> = q.cloudKeys().awaitAsList().toSet()

    private suspend fun upsert(row: SyncRow, applied: Boolean) =
        q.upsertCloud(row.table.wire, row.key, row.kind, row.data.toString(), row.updatedAt, row.deleted, applied)

    /** Stores pulled rows. Returns how many differ from the mirror; those wait to be applied. */
    suspend fun storePulled(rows: List<SyncRow>): Int {
        var changed = 0
        db.transaction {
            for (row in rows) {
                val existing = q.cloudRow(row.table.wire, row.key).awaitAsOneOrNull()
                val same = existing != null &&
                    existing.updated_at == row.updatedAt &&
                    existing.deleted == row.deleted &&
                    runCatching { Json.parseToJsonElement(existing.data_) }.getOrNull() == row.data
                if (!same) {
                    upsert(row, applied = false)
                    changed++
                }
            }
        }
        return changed
    }

    /** Rows the server took: the mirror holds them as this device's own. */
    suspend fun recordPushed(rows: List<SyncRow>) {
        db.transaction { rows.forEach { upsert(it, applied = true) } }
    }

    suspend fun setApplied(table: SyncTable, key: String) = q.setApplied(table.wire, key)

    suspend fun stamps(): Map<Pair<SyncTable, String>, Stamp> =
        q.stamps().awaitAsList().mapNotNull { s ->
            SyncTable.of(s.tbl)?.let { (it to s.key) to Stamp(s.fingerprint, s.stamp) }
        }.toMap()

    suspend fun putStamps(stamps: Map<Pair<SyncTable, String>, Stamp>) {
        if (stamps.isEmpty()) return
        db.transaction {
            stamps.forEach { (id, s) -> q.upsertStamp(id.first.wire, id.second, s.fingerprint, s.stamp) }
        }
    }

    suspend fun deleteStamps(ids: Collection<Pair<SyncTable, String>>) {
        if (ids.isEmpty()) return
        db.transaction { ids.forEach { q.deleteStamp(it.first.wire, it.second) } }
    }

    /** What the cloud holds, for Settings: titles in the library, progress rows and categories. */
    suspend fun counts() = Counts(
        library = q.countLibrary().awaitAsOne(),
        progress = q.countTable(SyncTable.PROGRESS.wire).awaitAsOne(),
        categories = q.countTable(SyncTable.CATEGORIES.wire).awaitAsOne(),
    )

    companion object {
        const val META_USER = "user_id"
        const val META_CURSOR = "cursor"

        /** Server clock minus device clock, ms. */
        const val META_OFFSET = "clock_offset"
        const val META_LAST_SYNC = "last_sync"

        /** Set once the first scan recorded this device's rows as they were before signing in. */
        const val META_BASELINE = "baseline"
    }
}
