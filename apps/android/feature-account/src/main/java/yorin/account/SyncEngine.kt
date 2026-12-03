package yorin.account

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import yorin.account.Keys.Owner

data class SyncReport(
    val pulled: Int = 0,
    val pushed: Int = 0,
    val applied: Int = 0,
    val counts: Counts = Counts(),
    /** Titles this device just put in the library (for the activity feed); empty on the first sync. */
    val added: List<SyncRow> = emptyList(),
)

/**
 * One sync (contract § Push and pull): note what changed here, pull to the end, apply what is newer in the cloud and
 * push what is newer here (at most [AccountApi.PUSH_BATCH] rows per call), then pull once more.
 *
 * **What changed here.** Each scan compares this device's rows with the fingerprints the last scan stored and stamps
 * the changed ones with the time (server clock). A row that differs from the mirror wins by that stamp: rows never
 * changed here have stamp 0 (or the app's own date, like the last read time) and so give way to the cloud.
 */
class SyncEngine(
    private val api: AccountApi,
    private val store: SyncStore,
    private val local: LocalLibrary,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val mutex = Mutex()

    /** Records local changes without the network. Returns whether anything changed since the last scan. */
    suspend fun scan(): Boolean = mutex.withLock { scanLocked().second }

    suspend fun run(token: String, userId: String): SyncReport = mutex.withLock {
        store.bindUser(userId)
        val firstSync = store.meta(StoreMeta.SYNCED) == null
        var (rows, _) = scanLocked()
        var pulled = pullAll(token).first
        var result = reconcile(rows)
        if (result.applied > 0) rows = scanLocked().first
        var pushed = push(token, result.push)
        var applied = result.applied
        val added = result.added
        val (again, changed) = pullAll(token)
        pulled += again
        if (changed > 0) {
            // Someone else synced meanwhile: take it now, and send what this device still has newer.
            result = reconcile(rows)
            if (result.applied > 0) scanLocked()
            pushed += push(token, result.push)
            applied += result.applied
        }
        store.setMeta(StoreMeta.SYNCED, "1")
        store.setMeta(SyncStore.META_LAST_SYNC, clock().toString())
        SyncReport(pulled, pushed, applied, store.counts(), if (firstSync) emptyList() else added)
    }

    private suspend fun offset() = store.metaLong(SyncStore.META_OFFSET)

    private suspend fun scanLocked(): Pair<List<LocalRow>, Boolean> {
        val offset = offset()
        val now = clock() + offset
        val rows = local.snapshot(store.cloudKeys())
        val stamps = store.stamps()
        val baseline = store.meta(SyncStore.META_BASELINE) != null
        val updates = mutableMapOf<Pair<SyncTable, String>, Stamp>()
        var changed = false
        val seen = HashSet<Pair<SyncTable, String>>(rows.size * 2)
        for (row in rows) {
            val id = row.table to row.key
            seen += id
            val fp = Rows.fingerprint(row.table, row.key, row.data)
            val old = stamps[id]
            when {
                old == null -> {
                    val default = Rows.isDefault(row.table, row.key, row.data)
                    val stamp = when {
                        row.hint > 0 -> row.hint + offset
                        !baseline || default -> 0
                        else -> now
                    }
                    updates[id] = Stamp(fp, stamp)
                    if (baseline && !default) changed = true
                }
                old.fingerprint == ADOPT -> updates[id] = Stamp(fp, old.stamp)
                // Stored before progress carried history times: the same row, not a change.
                Rows.isLegacyOf(old.fingerprint, fp) -> updates[id] = Stamp(fp, old.stamp)
                old.fingerprint != fp -> {
                    updates[id] = Stamp(fp, now)
                    changed = true
                }
            }
        }
        val gone = stamps.keys - seen
        if (gone.any { it.first == SyncTable.CATEGORIES }) changed = true
        store.putStamps(updates)
        store.deleteStamps(gone)
        if (!baseline) store.setMeta(SyncStore.META_BASELINE, "1")
        return rows to changed
    }

    /** Pulls every page after the stored cursor into the mirror. Returns (rows received, rows that changed). */
    private suspend fun pullAll(token: String): Pair<Int, Int> {
        var cursor = store.metaLong(SyncStore.META_CURSOR)
        var received = 0
        var changed = 0
        repeat(MAX_PAGES) {
            val page = api.syncPull(token, cursor)
            val arrived = clock()
            changed += store.storePulled(page.rows)
            store.setMeta(SyncStore.META_CURSOR, page.cursor.toString())
            page.serverTime?.let { store.setMeta(SyncStore.META_OFFSET, (it - arrived).toString()) }
            received += page.rows.size
            val stuck = page.cursor == cursor
            cursor = page.cursor
            if (!page.more || stuck) return received to changed
        }
        return received to changed
    }

    private suspend fun push(token: String, rows: List<SyncRow>): Int {
        var pushed = 0
        for (batch in rows.chunked(AccountApi.PUSH_BATCH)) {
            api.syncPush(token, batch)
            store.recordPushed(batch)
            pushed += batch.size
        }
        return pushed
    }

    private class Reconciled(val push: List<SyncRow>, val applied: Int, val added: List<SyncRow>)

    private suspend fun reconcile(rows: List<LocalRow>): Reconciled {
        val offset = offset()
        val cloudNow = clock() + offset
        val mirror = SyncTable.entries.associateWith { store.mirror(it) }
        val stamps = store.stamps()
        val locals = SyncTable.entries.associateWith { table ->
            rows.filter { it.table == table }.associateBy { it.key }.toMutableMap()
        }
        Rows.adoptCategoryKeys(
            locals.getValue(SyncTable.CATEGORIES),
            locals.getValue(SyncTable.LIBRARY),
            mirror.getValue(SyncTable.CATEGORIES),
        )
        val cloudCategories = mirror.getValue(SyncTable.CATEGORIES)

        val push = mutableListOf<SyncRow>()
        val added = mutableListOf<SyncRow>()
        val changes = mutableListOf<LocalChange>()
        val applied = mutableListOf<CloudRow>()
        val markApplied = mutableListOf<Pair<SyncTable, String>>()

        // Categories first: library rows refer to them.
        for (table in listOf(SyncTable.CATEGORIES, SyncTable.LIBRARY, SyncTable.PROGRESS)) {
            val here = locals.getValue(table)
            val cloud = mirror.getValue(table)
            for (key in (here.keys + cloud.keys).sorted()) {
                val l = here[key]
                val c = cloud[key]
                val stamp = stamps[table to key]?.stamp ?: 0
                when {
                    l != null && c == null -> {
                        val row = SyncRow(table, key, l.kind, l.data, if (stamp > 0) stamp else cloudNow, false)
                        push += row
                        if (table == SyncTable.LIBRARY && l.data.bool("favorite") == true) added += row
                    }
                    l != null && c != null -> {
                        if (!Rows.differs(table, key, l.data, c.row)) {
                            if (!c.applied) markApplied += table to key
                            continue
                        }
                        val localRow = SyncRow(table, key, l.kind, l.data, stamp, false)
                        if (Merge.replaces(localRow, c.row)) {
                            changes += Rows.change(l, c.row, cloudCategories, c.row.updatedAt - offset)
                            applied += c
                        } else {
                            // Unknown fields of the cloud row travel back unchanged.
                            val base = if (c.row.deleted) emptyMap() else c.row.data
                            var data = JsonObject(base + l.data)
                            if (table == SyncTable.LIBRARY) data = Rows.unionExternalIds(data, c.row.data)
                            val row = localRow.copy(data = data, updatedAt = maxOf(stamp, c.row.updatedAt + 1))
                            push += row
                            if (table == SyncTable.LIBRARY && l.data.bool("favorite") == true &&
                                (c.row.deleted || c.row.data.bool("favorite") != true)
                            ) {
                                added += row
                            }
                        }
                    }
                    c != null -> when (table) {
                        SyncTable.LIBRARY -> if (!c.applied) {
                            val item = Keys.parseItem(key)
                            if (!c.row.deleted && c.row.data.bool("favorite") == true && item != null) {
                                changes +=
                                    Rows.libraryChange(item, null, c.row, cloudCategories, c.row.updatedAt - offset)
                                applied += c
                            } else {
                                markApplied += table to key
                            }
                        }
                        // Waits for the chapter or episode to be listed here.
                        SyncTable.PROGRESS -> if (c.row.deleted && !c.applied) markApplied += table to key
                        SyncTable.CATEGORIES -> when {
                            c.row.deleted || here.containsKey(Rows.localCategoryKey(key)) -> {
                                // Another app's per-kind key (`anime:watching`) for a category this device files as
                                // `media:watching`: nothing to create or delete.
                                if (!c.applied) markApplied += table to key
                            }
                            !c.applied -> {
                                val owner = if (Keys.categoryKind(key) == "manga") Owner.MANGA else Owner.MEDIA
                                changes += LocalChange.CreateCategory(
                                    owner,
                                    c.row.data.string("name") ?: Keys.categoryName(key),
                                    c.row.data["order"]?.let { c.row.data.long("order") },
                                )
                                applied += c
                            }
                            // Deleted here after it synced: a tombstone.
                            else -> push += c.row.copy(deleted = true, updatedAt = maxOf(cloudNow, c.row.updatedAt + 1))
                        }
                    }
                }
            }
        }

        if (changes.isNotEmpty()) local.apply(changes)
        markApplied.forEach { store.setApplied(it.first, it.second) }
        applied.forEach { store.setApplied(it.row.table, it.row.key) }
        store.putStamps(
            applied.filterNot { it.row.table == SyncTable.CATEGORIES && it.row.deleted }
                .associate { (it.row.table to it.row.key) to Stamp(ADOPT, it.row.updatedAt) },
        )
        return Reconciled(push, applied.size, added)
    }

    companion object {
        /** A runaway server can't keep a sync pulling forever. */
        private const val MAX_PAGES = 10_000

        /** A stamp whose fingerprint the next scan takes from the row as it is then (a cloud row just applied). */
        internal const val ADOPT = "\u0000adopt"
    }
}

private object StoreMeta {
    const val SYNCED = "synced"
}

/** How rows compare, and how a cloud row becomes a local change. */
internal object Rows {

    /** The category names a library row lists (lowercase, kind dropped), when it lists them. */
    private fun categoryNames(data: JsonObject): Set<String>? =
        (data["categories"] as? JsonArray)?.mapNotNull { it.primitiveOrNull()?.content?.substringAfter(':') }?.toSet()

    private fun isChapter(key: String) = Keys.splitProgress(key).second.startsWith("ch:")

    /** The history time of a progress row (`read_at` or `seen_at`, ms), 0 when it has none. */
    fun historyTime(key: String, data: JsonObject): Long {
        val field = if (isChapter(key)) "read_at" else "seen_at"
        return if (data[field] == null) 0 else data.long(field)
    }

    private const val HISTORY = "|h="

    /** Whether [old] is a progress fingerprint from before history times that matches [fp] apart from them. */
    fun isLegacyOf(old: String, fp: String): Boolean =
        HISTORY !in old && HISTORY in fp && old == fp.substringBefore(HISTORY)

    /** The fields this app applies, as text: equal fingerprints mean nothing changed. */
    fun fingerprint(table: SyncTable, key: String, data: JsonObject): String = when (table) {
        SyncTable.LIBRARY -> {
            val favorite = data.bool("favorite") == true
            "f=$favorite|c=${if (favorite) categoryNames(data).orEmpty().sorted().joinToString(",") else ""}"
        }
        SyncTable.PROGRESS -> if (isChapter(key)) {
            "r=${data.bool("read") == true}|p=${data.long("last_page")}$HISTORY${historyTime(key, data)}"
        } else {
            "w=${data.bool("watched") == true}|p=${data.long("position_ms")}$HISTORY${historyTime(key, data)}"
        }
        SyncTable.CATEGORIES -> "n=${data.string("name")}|o=${data.long("order")}"
    }

    /** A row with nothing done to it here: not in the library, unread, unwatched. */
    fun isDefault(table: SyncTable, key: String, data: JsonObject): Boolean = when (table) {
        SyncTable.LIBRARY -> data.bool("favorite") != true
        SyncTable.PROGRESS -> if (isChapter(key)) {
            data.bool("read") != true && data.long("last_page") == 0L
        } else {
            data.bool("watched") != true && data.long("position_ms") == 0L
        }
        SyncTable.CATEGORIES -> false
    }

    /** Whether this device's row says something else than the cloud row (only the fields this app applies count). */
    fun differs(table: SyncTable, key: String, local: JsonObject, cloud: SyncRow): Boolean {
        val c = if (cloud.deleted) JsonObject(emptyMap()) else cloud.data
        return when (table) {
            SyncTable.LIBRARY -> {
                val favorite = local.bool("favorite") == true
                if (favorite != (c.bool("favorite") == true)) return true
                favorite && categoryNames(c).let { it != null && it != categoryNames(local).orEmpty() }
            }
            SyncTable.PROGRESS -> {
                // A history time here that the cloud lacks or has otherwise counts: Recents follow it.
                val history = historyTime(key, local).let { it > 0 && it != historyTime(key, c) }
                history || if (isChapter(key)) {
                    (local.bool("read") == true) != (c.bool("read") == true) ||
                        local.long("last_page") != c.long("last_page")
                } else {
                    (local.bool("watched") == true) != (c.bool("watched") == true) ||
                        local.long("position_ms") != c.long("position_ms")
                }
            }
            SyncTable.CATEGORIES ->
                cloud.deleted || local.string("name") != c.string("name") || local.long("order") != c.long("order")
        }
    }

    /** The key this device files a cloud category under: manga stays, every media kind is `media`. */
    fun localCategoryKey(key: String): String = when (Keys.categoryKind(key)) {
        "manga", "" -> key
        else -> Keys.category("media", Keys.categoryName(key))
    }

    /**
     * A media category the cloud already has under another app's per-kind key (`anime:airing`) is that row here too,
     * instead of a second `media:airing` copy. Library rows listing it are renamed with it.
     */
    fun adoptCategoryKeys(
        categories: MutableMap<String, LocalRow>,
        library: MutableMap<String, LocalRow>,
        cloud: Map<String, CloudRow>,
    ) {
        val renamed = mutableMapOf<String, String>()
        for (key in categories.keys.toList()) {
            if (Keys.categoryKind(key) != "media" || cloud.containsKey(key)) continue
            val name = Keys.categoryName(key)
            val kind = listOf("anime", "tv", "movie").firstOrNull { k ->
                cloud[Keys.category(k, name)]?.row?.deleted == false
            } ?: continue
            val to = Keys.category(kind, name)
            val row = categories.remove(key) ?: continue
            categories[to] = row.copy(key = to, data = JsonObject(row.data + ("kind" to JsonPrimitive(kind))))
            renamed[key] = to
        }
        if (renamed.isEmpty()) return
        library.replaceAll { _, row ->
            val list = row.data["categories"] as? JsonArray ?: return@replaceAll row
            val names = list.map { e ->
                e.primitiveOrNull()?.content?.let { renamed[it] ?: it }?.let(::JsonPrimitive)
                    ?: e
            }
            row.copy(data = JsonObject(row.data + ("categories" to JsonArray(names))))
        }
    }

    /** External ids are a union: ids only the cloud row has are kept. */
    fun unionExternalIds(data: JsonObject, cloud: JsonObject): JsonObject {
        val theirs = cloud.obj("external_ids") ?: return data
        val mine = data.obj("external_ids") ?: JsonObject(emptyMap())
        return JsonObject(data + ("external_ids" to JsonObject(theirs + mine)))
    }

    private fun categoryDisplay(categories: Map<String, CloudRow>, key: String): String =
        categories[key]?.row?.data?.string("name") ?: Keys.categoryName(key)

    fun libraryChange(
        item: Keys.Item,
        titleId: Long?,
        cloud: SyncRow,
        categories: Map<String, CloudRow>,
        atDevice: Long,
    ): LocalChange.Library {
        val d = cloud.data
        val favorite = !cloud.deleted && d.bool("favorite") == true
        val list = (d["categories"] as? JsonArray)?.mapNotNull { it.primitiveOrNull()?.content }
        return LocalChange.Library(
            owner = item.owner,
            titleId = titleId,
            sourceId = item.sourceId,
            url = item.url,
            kind = cloud.kind,
            title = d.string("title").orEmpty(),
            cover = d.string("cover")?.takeIf(String::isNotEmpty),
            favorite = favorite,
            addedAt = d.long("added_at").takeIf { it > 0 } ?: atDevice,
            categories = when {
                !favorite -> emptyList()
                list != null -> list.map { categoryDisplay(categories, it) }.distinctBy { it.lowercase() }
                else -> null
            },
            externalIds = d.obj("external_ids")?.mapNotNull { (k, v) -> v.text()?.let { k to it } }?.toMap().orEmpty(),
        )
    }

    fun change(l: LocalRow, cloud: SyncRow, categories: Map<String, CloudRow>, atDevice: Long): LocalChange {
        val d = if (cloud.deleted) JsonObject(emptyMap()) else cloud.data
        return when (val target = l.target) {
            is Target.Manga -> libraryChange(Keys.parseItem(l.key)!!, target.id, cloud, categories, atDevice)
            is Target.Media -> libraryChange(Keys.parseItem(l.key)!!, target.id, cloud, categories, atDevice)
            is Target.Chapter -> LocalChange.Chapter(
                target.id,
                read = if (cloud.deleted) false else d.bool("read"),
                lastPage = if (cloud.deleted) 0 else d["last_page"]?.let { d.long("last_page") },
                readAt = historyTime(l.key, d).takeIf { it > 0 },
            )
            is Target.Episodes -> LocalChange.Episodes(
                target.ids,
                watched = if (cloud.deleted) false else d.bool("watched"),
                positionMs = if (cloud.deleted) 0 else d["position_ms"]?.let { d.long("position_ms") },
                durationMs = d.long("duration_ms"),
                seenAt = historyTime(l.key, d).takeIf { it > 0 },
            )
            is Target.MangaCategory -> categoryChange(Owner.MANGA, target.id, cloud)
            is Target.MediaCategory -> categoryChange(Owner.MEDIA, target.id, cloud)
        }
    }

    private fun categoryChange(owner: Owner, id: Long, cloud: SyncRow): LocalChange = if (cloud.deleted) {
        LocalChange.DeleteCategory(owner, id)
    } else {
        LocalChange.UpdateCategory(
            owner,
            id,
            cloud.data.string("name") ?: Keys.categoryName(cloud.key),
            cloud.data["order"]?.let { cloud.data.long("order") },
        )
    }
}
