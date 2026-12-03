package mihon.feature.account

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState
import yorin.account.AccountApi
import yorin.account.Friend
import yorin.account.SharedItem

/** Whether "Recommend to a friend" shows: the account is on and signed in. */
@Composable
fun rememberCanRecommend(): Boolean {
    val context = LocalContext.current
    val account = remember { context.appGraph.yorinAccount }
    val enabled by account.preferences.enabled.collectAsState()
    val state by account.state.collectAsState()
    return enabled && state.signedIn
}

/**
 * "Recommend to a friend": pick friends, add a note, send. [item] builds the title as recommendations carry it;
 * [kind] is `manga`, `anime`, `movie` or `tv`.
 */
@Composable
fun RecommendDialog(kind: String, item: suspend () -> SharedItem, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val account = remember { context.appGraph.yorinAccount }
    var friends by remember { mutableStateOf<List<Friend>?>(null) }
    var picked by remember { mutableStateOf(emptySet<String>()) }
    var note by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    val sent = stringResource(MR.strings.account_recommend_sent)

    LaunchedEffect(Unit) {
        friends = runCatching { account.friends().filter { it.accepted } }
            .onFailure { context.toast(it.message) }
            .getOrDefault(emptyList())
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(MR.strings.account_recommend)) },
        text = {
            val list = friends
            when {
                list == null -> Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                list.isEmpty() -> Text(stringResource(MR.strings.account_recommend_no_friends))
                else -> Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    LazyColumn(Modifier.heightIn(max = 280.dp)) {
                        items(list, key = { it.userId }) { friend ->
                            val checked = friend.userId in picked
                            fun toggle() {
                                picked = if (checked) picked - friend.userId else picked + friend.userId
                            }
                            Row(
                                Modifier.fillMaxWidth().clickable(onClick = ::toggle).padding(vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Checkbox(checked = checked, onCheckedChange = { toggle() })
                                Avatar(friend.avatarUrl, friend.displayName, 32)
                                Spacer(Modifier.width(12.dp))
                                Text(friend.displayName)
                            }
                        }
                    }
                    OutlinedTextField(
                        value = note,
                        onValueChange = { note = it.take(AccountApi.NOTE_MAX) },
                        label = { Text(stringResource(MR.strings.account_recommend_note)) },
                        modifier = Modifier.fillMaxWidth(),
                        maxLines = 4,
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = picked.isNotEmpty() && !sending,
                onClick = {
                    sending = true
                    scope.launch {
                        runCatching { account.recommend(picked, kind, item(), note) }
                            .onSuccess {
                                context.toast(sent)
                                onDismiss()
                            }
                            .onFailure { context.toast(it.message) }
                        sending = false
                    }
                },
            ) { Text(stringResource(MR.strings.account_recommend_send)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}
