package mihon.feature.media.runtime

import android.content.Context
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import kotlinx.coroutines.CoroutineScope
import logcat.LogPriority
import mihon.core.metro.AppCoroutineScope
import mihon.feature.media.aniyomi.AniyomiExtensionManager
import shiori.domain.media.repository.MediaSourceRepoRepository
import tachiyomi.core.common.util.system.logcat
import java.io.File

@ContributesTo(AppScope::class)
@BindingContainer
object MediaRuntimeBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesMediaSourceManager(
        context: Context,
        network: NetworkHelper,
        repos: MediaSourceRepoRepository,
        @AppCoroutineScope scope: CoroutineScope,
        aniyomi: AniyomiExtensionManager,
    ): MediaSourceManager {
        // The app's client (cookie jar shared with the WebView, cache, DoH, default User-Agent) without the
        // Cloudflare solver: a challenge must reach the prelude and the user, never be solved automatically.
        val client = network.client.newBuilder()
            .apply { interceptors().removeAll { it is CloudflareInterceptor } }
            .build()
        val environment = MediaHostEnvironment(
            client = client,
            scope = scope,
            log = { level, message ->
                val priority = when (level) {
                    "error" -> LogPriority.ERROR
                    "warn" -> LogPriority.WARN
                    "info" -> LogPriority.INFO
                    else -> LogPriority.DEBUG
                }
                logcat(priority) { message }
            },
        )
        val prelude = lazy { MediaPrelude.fromAssets(context) }
        return MediaSourceManager(
            directory = File(context.filesDir, "media-sources"),
            repos = repos,
            fetcher = OkHttpMediaRepoFetcher(client),
            environment = environment,
            prelude = { prelude.value },
            settings = { id ->
                SharedPreferencesMediaSettingsStore(
                    context.getSharedPreferences("media_source_$id", Context.MODE_PRIVATE),
                    AndroidKeystoreSecretCipher,
                )
            },
            scope = scope,
            aniyomi = aniyomi,
        )
    }
}
