package mihon.feature.media.discover.onboarding

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.components.AdaptiveSheet
import kotlinx.coroutines.delay
import mihon.feature.media.ui.MediaMode
import mihon.feature.media.ui.extensions.MediaExtensionsScreen
import mihon.feature.media.ui.icon
import mihon.feature.media.ui.label
import mihon.feature.media.ui.tint
import mihon.feature.tracklibrary.TrackLibraryScreen
import mihon.feature.whatsnew.PageText
import mihon.feature.whatsnew.ShowcaseFooter
import mihon.feature.whatsnew.Stage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.CalendarMonth
import mihon.icons.materialsymbols.rounded.Explore
import mihon.icons.materialsymbols.rounded.KeyboardArrowDown
import mihon.icons.materialsymbols.rounded.Storage
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.roundedfilled.Extension
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

private const val PAGES = 4
private val PageHeight = 470.dp

/**
 * The first visit to Anime or Movies & TV: switch modes, add sources, bring your lists, ready. Four short pages in
 * the What's new showcase style. [onFinish] runs on Done or Skip; the pages' buttons dismiss it before navigating.
 */
@Composable
fun MediaOnboardingSheet(mode: MediaMode, onFinish: () -> Unit) {
    val navigator = LocalNavigator.currentOrThrow
    val pager = rememberPagerState { PAGES }
    val haptic = LocalHapticFeedback.current
    LaunchedEffect(pager.currentPage) {
        if (pager.currentPage > 0) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
    }
    AdaptiveSheet(onDismissRequest = onFinish) {
        Column(Modifier.padding(top = 8.dp, bottom = 16.dp)) {
            HorizontalPager(
                state = pager,
                modifier = Modifier.fillMaxWidth().height(PageHeight),
                verticalAlignment = Alignment.Top,
            ) { page ->
                when (page) {
                    0 -> ModesPage(active = pager.currentPage == 0)
                    1 -> ActionPage(
                        colors = listOf(Color(0xFF0B1E3A), mode.tint),
                        icon = MaterialSymbols.RoundedFilled.Extension,
                        title = MR.strings.media_onboarding_sources_title,
                        body = if (mode == MediaMode.MOVIES_TV) {
                            MR.strings.media_onboarding_addons
                        } else {
                            MR.strings.media_onboarding_sources
                        },
                        action = MR.strings.media_action_get_sources,
                        actionIcon = MaterialSymbols.Rounded.Storage,
                    ) {
                        onFinish()
                        navigator.push(MediaExtensionsScreen())
                    }
                    2 -> ActionPage(
                        colors = listOf(Color(0xFF02303A), Color(0xFF02A9FF)),
                        icon = MaterialSymbols.Rounded.Sync,
                        title = MR.strings.media_onboarding_import_title,
                        body = MR.strings.media_onboarding_import,
                        action = MR.strings.media_onboarding_import_action,
                        actionIcon = MaterialSymbols.Rounded.Sync,
                    ) {
                        onFinish()
                        navigator.push(TrackLibraryScreen())
                    }
                    else -> ActionPage(
                        colors = listOf(Color(0xFF1B1035), mode.tint),
                        icon = MaterialSymbols.Rounded.Explore,
                        title = MR.strings.media_onboarding_ready_title,
                        body = MR.strings.media_onboarding_ready,
                        secondIcon = MaterialSymbols.Rounded.CalendarMonth,
                    )
                }
            }
            ShowcaseFooter(pager, onFinish, MR.strings.media_onboarding_done)
        }
    }
}

@Composable
private fun ModesPage(active: Boolean) {
    var index by remember { mutableIntStateOf(1) }
    LaunchedEffect(active) {
        while (active) {
            delay(1600)
            index = (index + 1) % MediaMode.entries.size
        }
    }
    val mode = MediaMode.entries[index]
    val tint by animateColorAsState(mode.tint, tween(500), label = "tint")
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(Color(0xFF0F172A), tint.copy(alpha = 0.9f))) {
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.18f))
                    .border(0.5.dp, Color.White.copy(alpha = 0.4f), CircleShape)
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AnimatedContent(
                    targetState = mode,
                    transitionSpec = {
                        (slideInVertically { it } + fadeIn()) togetherWith (slideOutVertically { -it } + fadeOut())
                    },
                    label = "chip",
                ) { current ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(current.icon, null, tint = Color.White, modifier = Modifier.size(22.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(current.label(), color = Color.White, style = MaterialTheme.typography.titleMedium)
                    }
                }
                Icon(MaterialSymbols.Rounded.KeyboardArrowDown, null, tint = Color.White)
            }
        }
        PageText(MR.strings.media_onboarding_modes_title, MR.strings.media_onboarding_modes)
    }
}

@Composable
private fun ActionPage(
    colors: List<Color>,
    icon: ImageVector,
    title: StringResource,
    body: StringResource,
    action: StringResource? = null,
    actionIcon: ImageVector? = null,
    secondIcon: ImageVector? = null,
    onAction: () -> Unit = {},
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(colors) {
            Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                listOfNotNull(icon, secondIcon).forEach {
                    Box(
                        modifier = Modifier
                            .size(96.dp)
                            .clip(RoundedCornerShape(26.dp))
                            .background(Color.White.copy(alpha = 0.16f))
                            .border(0.5.dp, Color.White.copy(alpha = 0.35f), RoundedCornerShape(26.dp)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(it, null, tint = Color.White, modifier = Modifier.size(48.dp))
                    }
                }
            }
        }
        PageText(title, body)
        if (action != null) {
            FilledTonalButton(onClick = onAction, modifier = Modifier.padding(top = 14.dp)) {
                actionIcon?.let {
                    Icon(it, null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                }
                Text(stringResource(action))
            }
        }
    }
}
