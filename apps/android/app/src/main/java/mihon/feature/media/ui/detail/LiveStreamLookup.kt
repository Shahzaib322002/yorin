package mihon.feature.media.ui.detail

import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import mihon.feature.media.core.LaneState
import mihon.feature.media.core.LiveOffer
import mihon.feature.media.core.StreamLane
import mihon.feature.media.core.StreamLanes
import mihon.feature.media.core.StreamLookup
import mihon.feature.media.ui.mediaErrorMessage
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors

/** A picker's lookup: every provider's state as it answers ([live]), why it couldn't start ([error]), and Retry. */
class LiveLookup(val live: LiveOffer?, val error: String?, val retry: (String) -> Unit)

/** Starts the lookup over [lanes] when the picker opens; it stops with the picker. */
@Composable
fun rememberLiveLookup(lanes: suspend () -> List<StreamLane>): LiveLookup {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var lookup by remember { mutableStateOf<StreamLookup?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        try {
            lookup = StreamLookup(lanes(), scope) { laneError(context, it) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = mediaErrorMessage(context, e)
        }
    }
    val live by produceState<LiveOffer?>(null, lookup) { lookup?.state?.collect { value = it } }
    return LiveLookup(live, error) { key -> lookup?.retry(key) }
}

fun laneError(context: Context, e: Exception): String =
    if (e is StreamLanes.LaneTimeout) {
        context.stringResource(MR.strings.media_lane_timed_out)
    } else {
        mediaErrorMessage(context, e)
    }

/** The providers that have no streams to list yet: still searching (a spinner) or failed (why, and Retry). */
fun LiveOffer.unanswered(): List<Pair<StreamLane, LaneState>> = lanes.filter { (_, state) ->
    state == LaneState.Loading || state is LaneState.Failed
}

/** "Still searching: A, B…"; null once every provider answered. */
@Composable
fun stillSearchingText(live: LiveOffer?): String? {
    val pending = live?.pending.orEmpty()
    if (pending.isEmpty()) return null
    val names = if (pending.size > 4) pending.take(4).joinToString(", ") + "…" else pending.joinToString(", ")
    return stringResource(MR.strings.media_still_searching, names)
}

/** The phone picker's rows for providers still searching or failed. */
@Composable
fun LaneRows(live: LiveOffer, onRetry: (String) -> Unit) {
    val rows = live.unanswered()
    if (rows.isEmpty()) return
    GroupedSection(header = stringResource(MR.strings.media_lanes), footer = stillSearchingText(live)) {
        rows.forEachIndexed { index, (lane, state) ->
            if (index > 0) GroupedDivider()
            Row(
                Modifier
                    .fillMaxWidth()
                    .then(
                        if (state is LaneState.Failed) Modifier.clickable { onRetry(lane.key) } else Modifier,
                    )
                    .heightIn(min = 48.dp)
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(lane.name, style = MaterialTheme.typography.bodyLarge, maxLines = 1)
                    Text(
                        when (state) {
                            is LaneState.Failed -> state.message
                            else -> stringResource(MR.strings.media_lane_searching)
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = if (state is LaneState.Failed) {
                            IosColors.Red
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.width(10.dp))
                if (state is LaneState.Failed) {
                    Text(
                        stringResource(MR.strings.action_retry),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.primary,
                    )
                } else {
                    CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                }
            }
        }
    }
}
