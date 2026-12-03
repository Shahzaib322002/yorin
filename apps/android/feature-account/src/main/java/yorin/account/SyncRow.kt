package yorin.account

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

enum class SyncTable(val wire: String) {
    LIBRARY("library"),
    PROGRESS("progress"),
    CATEGORIES("categories"),
    ;

    companion object {
        fun of(wire: String) = entries.firstOrNull { it.wire == wire }
    }
}

/**
 * A row as the mirror keeps it: [key] is the `item_key`, `item_key\nunit_key` or `category_key`; [updatedAt] is ms on
 * the server's clock.
 */
data class SyncRow(
    val table: SyncTable,
    val key: String,
    /** Library only: `manga`, `anime`, `movie` or `tv`. */
    val kind: String?,
    val data: JsonObject,
    val updatedAt: Long,
    val deleted: Boolean,
) {
    fun toWire(): JsonObject = buildJsonObject {
        when (table) {
            SyncTable.LIBRARY -> {
                put("item_key", key)
                put("kind", kind)
            }
            SyncTable.PROGRESS -> {
                val (item, unit) = Keys.splitProgress(key)
                put("item_key", item)
                put("unit_key", unit)
            }
            SyncTable.CATEGORIES -> put("category_key", key)
        }
        put("data", data)
        put("updated_at", IsoTime.format(updatedAt))
        put("deleted", deleted)
    }

    companion object {
        fun fromWire(table: SyncTable, row: JsonObject): SyncRow {
            fun bad(what: String) = AccountError.Invalid("A ${table.wire} row without $what")
            val item = row.string("item_key")
            val key = when (table) {
                SyncTable.LIBRARY -> item ?: throw bad("item_key")
                SyncTable.PROGRESS -> Keys.progress(
                    item ?: throw bad("item_key"),
                    row.string("unit_key") ?: throw bad("unit_key"),
                )
                SyncTable.CATEGORIES -> row.string("category_key") ?: throw bad("category_key")
            }
            return SyncRow(
                table = table,
                key = key,
                kind = row.string("kind"),
                data = row["data"] as? JsonObject ?: JsonObject(emptyMap()),
                updatedAt = row.string("updated_at")?.let(IsoTime::parse) ?: throw bad("a valid updated_at"),
                deleted = row.bool("deleted") ?: false,
            )
        }
    }
}

/** The merge rule of the contract, the same on every client and on the server. */
object Merge {
    /**
     * Whether [incoming] replaces [local]: no local row (and not a tombstone), a newer time, or for progress an equal
     * time with a further position (missing counts as 0).
     */
    fun replaces(local: SyncRow?, incoming: SyncRow): Boolean {
        if (local == null) return !incoming.deleted
        return incoming.updatedAt > local.updatedAt ||
            (
                incoming.table == SyncTable.PROGRESS &&
                    incoming.updatedAt == local.updatedAt &&
                    incoming.data.long("position_ms") > local.data.long("position_ms")
                )
    }
}

internal fun JsonElement?.primitiveOrNull(): JsonPrimitive? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }

internal fun JsonObject.string(key: String): String? = this[key].primitiveOrNull()?.contentOrNull

internal fun JsonObject.bool(key: String): Boolean? = this[key].primitiveOrNull()?.booleanOrNull

/** A number, 0 when missing. */
internal fun JsonObject.long(key: String): Long {
    val p = this[key].primitiveOrNull() ?: return 0
    return p.longOrNull ?: p.doubleOrNull?.toLong() ?: 0
}

/** Text or a number as text: other apps may send ids as numbers. */
internal fun JsonElement?.text(): String? {
    val p = primitiveOrNull() ?: return null
    return if (p.isString) p.content else p.longOrNull?.toString() ?: p.content
}
