package mihon.feature.media.discover.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.PlanResult
import mihon.feature.media.ui.detail.MediaDetailScreen
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import eu.kanade.tachiyomi.util.system.toast as showToast

/** What tapping a catalog title does, and "Add to Plan to watch". */
class CatalogActions(val open: (CatalogMedia) -> Unit, val addToPlan: (CatalogMedia) -> Unit)

/**
 * Tapping an AniList title opens it on the source it matched (finding the match first, with a short "Finding…"
 * dialog), or its AniList info page when no source has it.
 */
@Composable
fun rememberCatalogActions(): CatalogActions {
    val navigator = LocalNavigator.currentOrThrow
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var pending by remember { mutableStateOf<CatalogMedia?>(null) }

    pending?.let { media ->
        LaunchedEffect(media) {
            val match = try {
                context.appGraph.catalogMatcher.match(media)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
            pending = null
            if (match != null) {
                navigator.push(MediaDetailScreen(match.sourceId, match.url, match.title, match.cover ?: media.cover))
            } else {
                navigator.push(CatalogInfoScreen(media))
            }
        }
        AlertDialog(
            onDismissRequest = { pending = null },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { pending = null }) { Text(stringResource(MR.strings.action_cancel)) }
            },
            title = { Text(media.title, maxLines = 2) },
            text = {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.5.dp)
                    Text(stringResource(MR.strings.discover_finding))
                }
            },
        )
    }

    return remember(navigator) {
        CatalogActions(
            open = { pending = it },
            addToPlan = { media ->
                scope.launch {
                    val result = try {
                        context.appGraph.catalogLibrary.addToPlanToWatch(media)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        PlanResult.NOT_FOUND
                    }
                    context.showToast(context.stringResource(planMessage(result), media.title))
                }
            },
        )
    }
}

fun planMessage(result: PlanResult) = when (result) {
    PlanResult.ADDED -> MR.strings.discover_added_plan
    PlanResult.ADDED_ON_ANILIST -> MR.strings.discover_added_anilist
    PlanResult.ALREADY -> MR.strings.discover_already_in_library
    PlanResult.NOT_FOUND -> MR.strings.discover_not_found_plan
}
