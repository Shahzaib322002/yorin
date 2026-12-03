package mihon.feature.media.download

import android.content.Context
import coil3.SingletonImageLoader
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/** Bytes each media cache takes now. */
data class MediaCacheSizes(val images: Long, val metadata: Long, val stremio: Long) {
    val total: Long get() = images + metadata + stremio
}

/**
 * The media caches that have a size limit: AniList and ani.zip answers, Stremio add-on answers, and Coil's image
 * cache. Downloads are not a cache and are never trimmed here.
 */
@Inject
@SingleIn(AppScope::class)
class MediaCaches(
    private val context: Context,
    private val preferences: MediaDownloadPreferences,
) {
    private val metadataDirs get() = listOf("anilist-catalog", "anizip").map { File(context.cacheDir, it) }
    private val stremioDirs get() = listOf(File(context.cacheDir, "stremio"))

    /** Coil's own default directory, so the limit applies to the cache that is already there. */
    val imageDir: File get() = File(context.cacheDir, "image_cache")

    fun imageCacheBytes(): Long = preferences.imageCacheMb.get() * MB

    /** Brings the answer caches back under their limits; run once per start. */
    suspend fun trim() = withContext(Dispatchers.IO) {
        CacheTrimmer.trim(metadataDirs, preferences.metadataCacheMb.get() * MB)
        CacheTrimmer.trim(stremioDirs, preferences.stremioCacheMb.get() * MB)
    }

    suspend fun sizes(): MediaCacheSizes = withContext(Dispatchers.IO) {
        MediaCacheSizes(
            images = CacheTrimmer.size(listOf(imageDir)),
            metadata = CacheTrimmer.size(metadataDirs),
            stremio = CacheTrimmer.size(stremioDirs),
        )
    }

    /** Empties every media cache. Answers come back from the network the next time they are needed. */
    suspend fun clear() = withContext(Dispatchers.IO) {
        CacheTrimmer.trim(metadataDirs + stremioDirs, 0)
        SingletonImageLoader.get(context).run {
            diskCache?.clear()
            memoryCache?.clear()
        }
    }

    companion object {
        const val MB = 1024L * 1024L
    }
}

object CacheTrimmer {
    /** Deletes the least recently written files under [dirs] until together they take at most [maxBytes]. */
    fun trim(dirs: List<File>, maxBytes: Long): Long {
        val files = dirs.flatMap { dir -> dir.walkTopDown().filter { it.isFile }.toList() }
            .sortedBy { it.lastModified() }
        var total = files.sumOf { it.length() }
        var freed = 0L
        for (file in files) {
            if (total <= maxBytes) break
            val length = file.length()
            if (file.delete()) {
                total -= length
                freed += length
            }
        }
        return freed
    }

    fun size(dirs: List<File>): Long = dirs.sumOf { dir ->
        dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }
}
