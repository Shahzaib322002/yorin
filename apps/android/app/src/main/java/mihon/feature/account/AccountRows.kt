package mihon.feature.account

import android.text.format.DateUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.ChevronRight
import mihon.icons.materialsymbols.rounded.Group
import mihon.icons.materialsymbols.rounded.Person
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.util.collectAsState as collectPreference

/**
 * The top of the Settings tab, as the iOS app's Apple ID row: signed in, the account (picture, name, when it last
 * synced) and Friends with a count of what is waiting; otherwise one row that invites to set it up.
 */
@Composable
fun AccountSettingsRows(onClickAccount: () -> Unit, onClickFriends: () -> Unit, modifier: Modifier = Modifier) {
    val account = LocalContext.current.appGraph.yorinAccount
    // A build without an account backend shows no account rows at all.
    if (!account.available) return
    val enabled by account.preferences.enabled.collectPreference()
    val state by account.state.collectAsState()
    val social by account.social.collectAsState()

    GroupedSection(modifier = modifier) {
        if (!enabled || !state.signedIn) {
            GroupedRow(
                title = stringResource(MR.strings.account_title),
                subtitle = stringResource(MR.strings.account_row_signed_out),
                icon = MaterialSymbols.Rounded.Person,
                iconColor = IosColors.Blue,
                onClick = onClickAccount,
            )
            return@GroupedSection
        }
        AccountProfileRow(state, onClickAccount)
        GroupedDivider()
        val pending = social.pending
        GroupedRow(
            title = stringResource(MR.strings.account_friends),
            icon = MaterialSymbols.Rounded.Group,
            iconColor = IosColors.Pink,
            trailing = if (pending > 0) {
                { CountBadge(pending) }
            } else {
                null
            },
            onClick = onClickFriends,
        )
    }
}

@Composable
private fun AccountProfileRow(state: YorinAccount.State, onClick: () -> Unit) {
    // Re-read "2 min ago" every minute.
    val now by produceState(System.currentTimeMillis(), state.lastSync) {
        while (true) {
            delay(60_000)
            value = System.currentTimeMillis()
        }
    }
    val line = when {
        state.syncing -> stringResource(MR.strings.account_syncing)
        state.syncError != null -> stringResource(MR.strings.account_sync_failed, state.syncError)
        state.lastSync > 0 -> stringResource(
            MR.strings.account_row_synced,
            DateUtils.getRelativeTimeSpanString(state.lastSync, maxOf(now, state.lastSync), DateUtils.MINUTE_IN_MILLIS)
                .toString(),
        )
        else -> stringResource(MR.strings.account_never_synced)
    }
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(state.avatarUrl, state.displayName, 56)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                state.displayName,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                stringResource(MR.strings.account_title) + " · " + line,
                style = MaterialTheme.typography.bodySmall,
                color = if (state.syncError != null) {
                    MaterialTheme.colorScheme.error
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Icon(
            imageVector = MaterialSymbols.Rounded.ChevronRight,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
            modifier = Modifier.padding(start = 4.dp).size(22.dp),
        )
    }
}

/** The red iOS count bubble. */
@Composable
internal fun CountBadge(count: Int) {
    val description = stringResource(MR.strings.account_friends_badge, count)
    Text(
        text = if (count > 99) "99+" else count.toString(),
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.SemiBold,
        color = Color.White,
        modifier = Modifier
            .padding(start = 8.dp)
            .clip(CircleShape)
            .background(IosColors.Red)
            .padding(horizontal = 7.dp, vertical = 1.dp)
            .semantics { contentDescription = description },
    )
}
