package mihon.feature.media.tracking

import android.content.Context
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.domain.base.BasePreferences
import eu.kanade.tachiyomi.data.track.TrackerManager
import eu.kanade.tachiyomi.data.track.anime.AnimeTrackers
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.await
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.core.EpisodeMapper
import mihon.feature.media.tracking.tv.TvTrackers
import mihon.feature.ratings.PersonalRatings
import okhttp3.Request
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.repository.MediaEpisodeRepository
import shiori.domain.media.repository.MediaRepository
import shiori.domain.media.repository.MediaTrackRepository
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore
import tachiyomi.core.common.preference.getEnum
import java.io.File
import java.util.concurrent.TimeUnit

@Inject
@SingleIn(AppScope::class)
class MediaTrackingPreferences(
    private val preferenceStore: PreferenceStore,
    private val basePreferences: BasePreferences,
) : TrackingSettings {

    val updateMode: Preference<TrackingUpdateMode> =
        preferenceStore.getEnum("pref_media_tracking_update_mode", TrackingUpdateMode.ALWAYS)

    private val prompted = preferenceStore.getStringSet(Preference.appStateKey("media_tracking_prompted"), emptySet())

    private val declined = preferenceStore.getStringSet(Preference.appStateKey("media_tracking_declined"), emptySet())

    override val mode: TrackingUpdateMode get() = updateMode.get()
    override val incognito: Boolean get() = basePreferences.incognitoMode.get()

    override fun wasPrompted(mediaId: Long) = mediaId.toString() in prompted.get()

    override fun setPrompted(mediaId: Long) = prompted.set(prompted.get() + mediaId.toString())

    override fun declinedCatchUp(mediaId: Long): Int =
        declined.get().firstNotNullOfOrNull { entry ->
            entry.split('=').takeIf { it.size == 2 && it[0] == mediaId.toString() }?.get(1)?.toIntOrNull()
        } ?: 0

    override fun setDeclinedCatchUp(mediaId: Long, progress: Int) {
        val prefix = "$mediaId="
        declined.set(declined.get().filterNot { it.startsWith(prefix) }.toSet() + "$prefix$progress")
    }
}

/** Sync states and the offline queue in app-state preferences, so backups don't carry them. */
class PreferenceTrackSyncStore(preferenceStore: PreferenceStore, private val json: Json) : TrackSyncStore {

    private val metaPref = preferenceStore.getObjectFromString(
        key = Preference.appStateKey("media_tracking_meta"),
        defaultValue = emptyMap(),
        serializer = { json.encodeToString(it) },
        deserializer = { runCatching { json.decodeFromString<Map<String, SyncMeta>>(it) }.getOrDefault(emptyMap()) },
    )

    private val queuePref = preferenceStore.getObjectFromString(
        key = Preference.appStateKey("media_tracking_queue"),
        defaultValue = emptyList(),
        serializer = { json.encodeToString(it) },
        deserializer = { runCatching { json.decodeFromString<List<RetryItem>>(it) }.getOrDefault(emptyList()) },
    )

    override fun meta(mediaId: Long, trackerId: Long): SyncMeta? = metaPref.get()[
        TrackSyncStore.key(
            mediaId,
            trackerId,
        ),
    ]

    override fun allMeta(): Map<String, SyncMeta> = metaPref.get()

    @Synchronized
    override fun setMeta(mediaId: Long, trackerId: Long, meta: SyncMeta?) {
        val key = TrackSyncStore.key(mediaId, trackerId)
        metaPref.set(if (meta == null) metaPref.get() - key else metaPref.get() + (key to meta))
    }

    override fun queue(): List<RetryItem> = queuePref.get()

    override fun setQueue(items: List<RetryItem>) = queuePref.set(items)
}

/**
 * Tracker ids from the source (`getDetail.malId` / `anilistId`) filled in from ani.zip, which also gives the
 * episode mapping. ani.zip answers are cached for 7 days.
 */
class AniZipIdResolver(
    private val mediaRepository: MediaRepository,
    private val network: NetworkHelper,
    private val cacheDir: File,
    private val clock: () -> Long = System::currentTimeMillis,
) : TrackingIdResolver {

    override suspend fun resolve(media: Media): ResolvedIds {
        val stored = mediaRepository.getExternalIdsByMediaIds(listOf(media.id))[media.id].orEmpty()
            .associate { it.provider to it.externalId }
        val anilist = stored[AnimeTrackers.provider(AnimeTrackers.ANILIST)]?.toLongOrNull()
        val mal = stored[AnimeTrackers.provider(AnimeTrackers.MAL)]?.toLongOrNull()
        val query = when {
            anilist != null -> "anilist_id" to anilist
            mal != null -> "mal_id" to mal
            else -> null
        }
        val body = query?.let { (key, id) -> runCatching { fetch(key, id) }.getOrNull() }
        val fromAniZip = body?.let(AniZipIds::parse).orEmpty()
        val ids = buildMap {
            putAll(fromAniZip)
            AnimeTrackers.run { listOf(MAL, ANILIST, KITSU) }.forEach { trackerId ->
                stored[AnimeTrackers.provider(trackerId)]?.toLongOrNull()?.let { put(trackerId, it) }
            }
        }
        ids.forEach { (trackerId, id) ->
            val provider = AnimeTrackers.provider(trackerId)
            if (stored[provider] == null) {
                mediaRepository.upsertExternalId(MediaExternalId(media.id, provider, id.toString()))
            }
        }
        val mapper = body?.let { runCatching { EpisodeMapper.fromAniZip(it) }.getOrNull() }
            ?.takeIf { it.mappings.isNotEmpty() }
        return ResolvedIds(ids, mapper)
    }

    private suspend fun fetch(key: String, id: Long): String = withContext(Dispatchers.IO) {
        val file = File(cacheDir, "$key-$id.json")
        if (file.exists() && clock() - file.lastModified() < CACHE_MS) return@withContext file.readText()
        val request = Request.Builder().url("https://api.ani.zip/mappings?$key=$id").get().build()
        network.client.newCall(request).await().use { response ->
            if (!response.isSuccessful) {
                // A stale answer beats none.
                if (file.exists()) return@withContext file.readText()
                throw IllegalStateException("ani.zip ${response.code}")
            }
            response.body.string().also {
                cacheDir.mkdirs()
                file.writeText(it)
            }
        }
    }

    companion object {
        private val CACHE_MS = TimeUnit.DAYS.toMillis(7)
    }
}

object AniZipIds {
    /** Tracker id → remote id from ani.zip's `mappings`. */
    fun parse(json: String): Map<Long, Long> {
        val mappings = runCatching { Json.parseToJsonElement(json).jsonObject["mappings"] as? JsonObject }
            .getOrNull() ?: return emptyMap()
        fun id(key: String) = (mappings[key] as? JsonPrimitive)?.let { it.longOrNull ?: it.content.toLongOrNull() }
        return buildMap {
            id("mal_id")?.let { put(AnimeTrackers.MAL, it) }
            id("anilist_id")?.let { put(AnimeTrackers.ANILIST, it) }
            id("kitsu_id")?.let { put(AnimeTrackers.KITSU, it) }
        }
    }
}

@ContributesTo(AppScope::class)
@BindingContainer
object MediaTrackingBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesMediaTrackingManager(
        context: Context,
        trackerManager: TrackerManager,
        tracks: MediaTrackRepository,
        mediaRepository: MediaRepository,
        episodes: MediaEpisodeRepository,
        preferenceStore: PreferenceStore,
        preferences: MediaTrackingPreferences,
        personalRatings: PersonalRatings,
        network: NetworkHelper,
        json: Json,
        tvTrackers: TvTrackers,
        @AppCoroutineScope scope: CoroutineScope,
    ): MediaTrackingManager = MediaTrackingManager(
        trackers = {
            listOf(
                trackerManager.aniList.animeApi,
                trackerManager.myAnimeList.animeApi,
                trackerManager.kitsu.animeApi,
                tvTrackers.trakt,
                tvTrackers.simkl,
            )
        },
        tracks = tracks,
        mediaRepository = mediaRepository,
        episodes = episodes,
        store = PreferenceTrackSyncStore(preferenceStore, json),
        settings = preferences,
        ids = AniZipIdResolver(mediaRepository, network, File(context.cacheDir, "anizip")),
        scores = object : PersonalScoreStore {
            override fun get(key: String) = personalRatings.scores.get()[key]
            override fun set(key: String, score: Int?) = personalRatings.setScore(key, score)
        },
        scheduler = { at -> MediaTrackingWorker.scheduleRetry(context, at) },
        scope = scope,
    )
}
