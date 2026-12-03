package mihon.feature.media.discover

import android.content.Context
import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.BindingContainer
import dev.zacsweers.metro.ContributesTo
import dev.zacsweers.metro.Provides
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.ui.player.OkHttpMediaHttp
import java.io.File

@ContributesTo(AppScope::class)
@BindingContainer
object DiscoverBindings {

    @Provides
    @SingleIn(AppScope::class)
    fun providesAniListCatalogClient(context: Context, network: NetworkHelper): AniListCatalogClient =
        AniListCatalogClient(
            http = OkHttpMediaHttp(network.client),
            cache = FileCatalogCache(File(context.cacheDir, "anilist-catalog")),
        )
}
