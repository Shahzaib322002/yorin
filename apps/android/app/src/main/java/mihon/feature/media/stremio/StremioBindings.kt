package mihon.feature.media.stremio

import android.content.Context
import androidx.core.content.edit
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import kotlinx.coroutines.CoroutineScope
import mihon.core.metro.AppCoroutineScope
import mihon.core.metro.IsDebugBuild
import mihon.feature.media.discover.FileCatalogCache
import mihon.feature.media.runtime.AndroidKeystoreSecretCipher
import mihon.feature.sourcehealth.SourceHealthMonitor
import shiori.domain.media.repository.StremioAddonRepository
import java.io.File

@ContributesTo(AppScope::class)
@BindingContainer
object StremioBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesStremioClient(
        context: Context,
        network: NetworkHelper,
        @IsDebugBuild isDebugBuild: Boolean,
    ): StremioClient {
        val http = OkHttpMediaHttp(network.client)
        return StremioClient(
            http = if (isDebugBuild) StremioFixtureAddon.wrap(http) else http,
            cache = FileCatalogCache(File(context.cacheDir, "stremio")),
        )
    }

    @Provides
    @SingleIn(AppScope::class)
    fun providesStremioAddonManager(
        context: Context,
        repository: StremioAddonRepository,
        client: StremioClient,
        preferences: StremioPreferences,
        health: SourceHealthMonitor,
        @AppCoroutineScope scope: CoroutineScope,
    ): StremioAddonManager {
        val store = context.getSharedPreferences("stremio_addon_urls", Context.MODE_PRIVATE)
        val secrets = object : StremioSecretStore {
            override fun get(key: String): String? =
                store.getString(key, null)?.let { runCatching { AndroidKeystoreSecretCipher.decrypt(it) }.getOrNull() }

            override fun put(key: String, url: String) =
                store.edit { putString(key, AndroidKeystoreSecretCipher.encrypt(url)) }

            override fun remove(key: String) = store.edit { remove(key) }
        }
        return StremioAddonManager(
            repository = repository,
            client = client,
            secrets = secrets,
            preferences = preferences,
            health = health,
            snapshot = { path ->
                runCatching { context.assets.open(path).use { it.readBytes().decodeToString() } }.getOrNull()
            },
            scope = scope,
        )
    }

    @Provides
    @SingleIn(AppScope::class)
    fun providesStremioProvider(addons: StremioAddonManager, client: StremioClient): StremioProvider =
        StremioProvider(addons, client)

    @Provides
    @SingleIn(AppScope::class)
    fun providesKitsuMappingClient(context: Context, network: NetworkHelper): KitsuMappingClient =
        KitsuMappingClient(OkHttpMediaHttp(network.client), File(context.cacheDir, "kitsu-mappings"))

    @Provides
    @SingleIn(AppScope::class)
    fun providesAnimeDetector(context: Context, network: NetworkHelper): AnimeDetector =
        AnimeDetector(OkHttpMediaHttp(network.client), File(context.cacheDir, "anime-detect"))
}
