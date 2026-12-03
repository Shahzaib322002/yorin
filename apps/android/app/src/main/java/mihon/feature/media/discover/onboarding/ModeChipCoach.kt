package mihon.feature.media.discover.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Popup
import eu.kanade.tachiyomi.BuildConfig
import mihon.app.di.appGraph
import mihon.feature.media.ui.MediaMode
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState

/**
 * A one-time tip under the mode chip, once nothing else is on screen: What's new seen and, in a media mode, the
 * onboarding sheet done. Tapping it or the chip dismisses it for good.
 */
@Composable
fun ModeChipCoachMark(mode: MediaMode) {
    val graph = LocalContext.current.appGraph
    val preferences = graph.discoverPreferences
    val shown by preferences.chipCoachShown.collectAsState()
    val onboarded by preferences.onboarded.collectAsState()
    val seenVersion by graph.basePreferences.whatsNewSeenVersion.collectAsState()
    val firstRunDone by graph.basePreferences.shownOnboardingFlow.collectAsState()
    if (shown || !firstRunDone || seenVersion < BuildConfig.VERSION_CODE) return
    if (mode.isMedia && !onboarded) return
    val offset = with(LocalDensity.current) { IntOffset(8.dp.roundToPx(), 48.dp.roundToPx()) }
    Popup(offset = offset, onDismissRequest = { preferences.chipCoachShown.set(true) }) {
        Column(
            modifier = Modifier
                .widthIn(max = 260.dp)
                .shadow(8.dp, RoundedCornerShape(14.dp))
                .clip(RoundedCornerShape(14.dp))
                .background(MaterialTheme.colorScheme.inverseSurface)
                .clickable { preferences.chipCoachShown.set(true) }
                .padding(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Text(
                stringResource(MR.strings.media_coach_title),
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.inverseOnSurface,
            )
            Text(
                stringResource(MR.strings.media_coach_body),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.inverseOnSurface,
            )
        }
    }
}
