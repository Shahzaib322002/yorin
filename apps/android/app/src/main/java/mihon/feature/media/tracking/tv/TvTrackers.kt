package mihon.feature.media.tracking.tv

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.data.track.simkl.SimklAccount
import eu.kanade.tachiyomi.data.track.simkl.SimklApi
import eu.kanade.tachiyomi.data.track.trakt.TraktAccount
import eu.kanade.tachiyomi.data.track.trakt.TraktApi
import eu.kanade.tachiyomi.network.NetworkHelper
import tachiyomi.core.common.preference.PreferenceStore

/** The Movies & TV trackers, Trakt and Simkl, with their logins. */
@Inject
@SingleIn(AppScope::class)
class TvTrackers(preferenceStore: PreferenceStore, network: NetworkHelper) {
    val traktAccount = TraktAccount(preferenceStore)
    val simklAccount = SimklAccount(preferenceStore)

    val trakt by lazy { TraktApi(BuildConfig.TRAKT_CLIENT_ID, traktAccount, network.client) }
    val simkl by lazy { SimklApi(BuildConfig.SIMKL_CLIENT_ID, BuildConfig.VERSION_NAME, simklAccount, network.client) }

    val tmdb by lazy { TmdbClient(BuildConfig.TMDB_READ_TOKEN, network.client) }
}
