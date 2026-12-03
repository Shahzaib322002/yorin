package mihon.feature.account

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import tachiyomi.core.common.preference.Preference
import tachiyomi.core.common.preference.PreferenceStore

@Inject
@SingleIn(AppScope::class)
class AccountPreferences(preferenceStore: PreferenceStore) {

    /** Settings › Yorin account (beta): accounts and sync are off until this is on. */
    val enabled: Preference<Boolean> = preferenceStore.getBoolean("yorin_account_beta", false)
}
