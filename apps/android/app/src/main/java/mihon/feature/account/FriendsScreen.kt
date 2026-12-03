package mihon.feature.account

import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import yorin.account.Activity
import yorin.account.Friend
import yorin.account.FriendRequest
import yorin.account.Recommendation

/** Settings › Yorin account › Friends: add by code, requests, recommendations to you, friends and their activity. */
object FriendsScreen : Screen() {

    private class Data(
        val friends: List<Friend>,
        val inbox: List<Recommendation>,
        val feed: List<Activity>,
    )

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val account = remember { context.appGraph.yorinAccount }
        val state by account.state.collectAsState()
        var reload by remember { mutableIntStateOf(0) }
        var data by remember { mutableStateOf<Data?>(null) }
        var error by remember { mutableStateOf<String?>(null) }
        var code by remember { mutableStateOf("") }
        var removing by remember { mutableStateOf<Friend?>(null) }

        LaunchedEffect(reload, state.userId) {
            if (state.userId == null) return@LaunchedEffect
            runCatching { Data(account.friends(), account.inbox(), account.feed()) }
                .onSuccess {
                    data = it
                    error = null
                    account.publishSocial(it.friends, it.inbox)
                }
                .onFailure { error = it.message }
        }

        fun launch(block: suspend () -> Unit) = scope.launch {
            runCatching { block() }.onFailure { context.toast(it.message) }
            reload++
        }

        val messages = mapOf(
            FriendRequest.REQUESTED to stringResource(MR.strings.account_friends_requested),
            FriendRequest.ACCEPTED to stringResource(MR.strings.account_friends_accepted),
            FriendRequest.NOT_FOUND to stringResource(MR.strings.account_friends_not_found),
            FriendRequest.SELF to stringResource(MR.strings.account_friends_self),
        )
        val names = data?.friends.orEmpty().associate { it.userId to it.displayName }
        val you = stringResource(MR.strings.account_you)

        Scaffold(
            topBar = { AppBar(title = stringResource(MR.strings.account_friends), navigateUp = navigator::pop) },
        ) { padding ->
            if (state.userId == null) {
                Box(Modifier.fillMaxSize().padding(padding).padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(MR.strings.account_needs_sign_in))
                }
                return@Scaffold
            }
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    top = padding.calculateTopPadding() + 16.dp,
                    bottom = padding.calculateBottomPadding() + 16.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                item(key = "add") {
                    GroupedSection(header = stringResource(MR.strings.account_friends_add)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            OutlinedTextField(
                                value = code,
                                onValueChange = { code = it.uppercase().take(12) },
                                singleLine = true,
                                placeholder = { Text(stringResource(MR.strings.account_friend_code)) },
                                modifier = Modifier.weight(1f),
                            )
                            Spacer(Modifier.width(12.dp))
                            Button(
                                enabled = code.count { it.isLetterOrDigit() } == 8,
                                onClick = {
                                    launch {
                                        val result = account.requestFriend(code)
                                        context.toast(messages[result])
                                        if (result == FriendRequest.REQUESTED ||
                                            result == FriendRequest.ACCEPTED
                                        ) {
                                            code = ""
                                        }
                                    }
                                },
                            ) { Text(stringResource(MR.strings.account_friends_add_action)) }
                        }
                    }
                }
                val current = data
                if (current == null) {
                    item(key = "loading") {
                        Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                            if (error != null) {
                                Text(error.orEmpty(), color = MaterialTheme.colorScheme.error)
                            } else {
                                CircularProgressIndicator()
                            }
                        }
                    }
                    return@LazyColumn
                }
                val requests = current.friends.filter { !it.accepted }
                if (requests.isNotEmpty()) {
                    item(key = "requests") {
                        GroupedSection(header = stringResource(MR.strings.account_friends_requests)) {
                            requests.forEachIndexed { i, f ->
                                if (i > 0) GroupedDivider(startInset = 16.dp)
                                FriendRow(f) {
                                    if (f.incoming) {
                                        TextButton(onClick = { launch { account.acceptFriend(f.userId) } }) {
                                            Text(stringResource(MR.strings.account_friends_accept))
                                        }
                                        TextButton(onClick = { launch { account.removeFriend(f.userId) } }) {
                                            Text(stringResource(MR.strings.account_friends_decline))
                                        }
                                    } else {
                                        TextButton(onClick = { launch { account.removeFriend(f.userId) } }) {
                                            Text(stringResource(MR.strings.action_cancel))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                item(key = "inbox") {
                    GroupedSection(header = stringResource(MR.strings.account_inbox)) {
                        if (current.inbox.isEmpty()) {
                            GroupedRow(title = stringResource(MR.strings.account_inbox_empty), chevron = false)
                        }
                        current.inbox.forEachIndexed { i, r ->
                            if (i > 0) GroupedDivider(startInset = 16.dp)
                            TitleRow(
                                title = r.item.title,
                                cover = r.item.cover,
                                line = stringResource(MR.strings.account_inbox_from, names[r.sender] ?: "?") +
                                    (r.note.takeIf(String::isNotBlank)?.let { " · “$it”" } ?: ""),
                                unseen = !r.seen,
                                onClick = {
                                    scope.launch {
                                        if (!r.seen) runCatching { account.markSeen(r.id) }
                                        RecommendationOpener.open(context, navigator, r.kind, r.item)
                                    }
                                },
                            )
                        }
                    }
                }
                item(key = "friends") {
                    val friends = current.friends.filter { it.accepted }
                    GroupedSection(header = stringResource(MR.strings.account_friends)) {
                        if (friends.isEmpty()) {
                            GroupedRow(
                                title = stringResource(
                                    MR.strings.account_friends_none,
                                    state.profile?.friendCode.orEmpty(),
                                ),
                                chevron = false,
                            )
                        }
                        friends.forEachIndexed { i, f ->
                            if (i > 0) GroupedDivider(startInset = 16.dp)
                            FriendRow(f, onClick = { removing = f })
                        }
                    }
                }
                item(key = "feed") {
                    GroupedSection(header = stringResource(MR.strings.account_feed)) {
                        if (current.feed.isEmpty()) {
                            GroupedRow(title = stringResource(MR.strings.account_feed_empty), chevron = false)
                        }
                        current.feed.forEachIndexed { i, a ->
                            if (i > 0) GroupedDivider(startInset = 16.dp)
                            val who = if (a.userId == state.userId) you else names[a.userId] ?: "?"
                            val res = when (a.kind) {
                                "finished" -> MR.strings.account_feed_finished
                                "started" -> MR.strings.account_feed_started
                                "rated" -> MR.strings.account_feed_rated
                                else -> MR.strings.account_feed_added
                            }
                            TitleRow(
                                title = stringResource(res, who, a.item.title),
                                cover = a.item.cover,
                                line = DateUtils.getRelativeTimeSpanString(a.createdAt).toString(),
                                unseen = false,
                                onClick = {
                                    scope.launch {
                                        RecommendationOpener.open(context, navigator, a.itemKind ?: "manga", a.item)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }

        removing?.let { friend ->
            ConfirmDialog(
                text = stringResource(MR.strings.account_friends_remove, friend.displayName),
                confirm = stringResource(MR.strings.action_remove),
                onDismiss = { removing = null },
                onConfirm = {
                    removing = null
                    launch { account.removeFriend(friend.userId) }
                },
            )
        }
    }
}

@Composable
private fun FriendRow(friend: Friend, onClick: (() -> Unit)? = null, actions: @Composable () -> Unit = {}) {
    Row(
        Modifier
            .fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(friend.avatarUrl, friend.displayName, 36)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(friend.displayName, style = MaterialTheme.typography.bodyLarge)
            if (!friend.accepted && !friend.incoming) {
                Text(
                    stringResource(MR.strings.account_friends_pending),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        actions()
    }
}

@Composable
private fun TitleRow(title: String, cover: String?, line: String, unseen: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AsyncImage(
            model = cover,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.width(40.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(6.dp)),
        )
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                title,
                style = MaterialTheme.typography.bodyLarge,
                color = if (unseen) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                line,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
