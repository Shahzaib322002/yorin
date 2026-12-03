package mihon.feature.whatsnew

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.icerock.moko.resources.StringResource
import eu.kanade.tachiyomi.util.system.friendsConfigured
import mihon.feature.brand.YorinColors
import mihon.feature.brand.YorinIcon
import mihon.feature.brand.YorinWordmark
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.rounded.Group
import mihon.icons.materialsymbols.rounded.LocalLibrary
import mihon.icons.materialsymbols.rounded.Settings
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.rounded.Verified
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection

/** The versionCode that renamed Shiori to Yorin. */
const val BRAND_SHOWCASE_VERSION = 52

private const val PAGES = 2

/** "Shiori is now Yorin": the new name and icon, then what stays the same. */
@Composable
fun BrandShowcase(onFinish: () -> Unit, finishLabel: StringResource = MR.strings.whats_new_done) {
    val pager = rememberPagerState { PAGES }
    Column(Modifier.padding(bottom = 16.dp)) {
        HorizontalPager(state = pager, modifier = Modifier.fillMaxWidth().height(ShowcaseHeight)) { page ->
            if (page == 0) NamePage() else SameAppPage()
        }
        ShowcaseFooter(pager, onFinish, finishLabel)
    }
}

@Composable
private fun NamePage() {
    val transition = rememberInfiniteTransition(label = "brand")
    val float by transition.animateFloat(
        -1f,
        1f,
        infiniteRepeatable(tween(2800, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "float",
    )
    val glow by transition.animateFloat(
        0.18f,
        0.42f,
        infiniteRepeatable(tween(2200, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "glow",
    )
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Stage(listOf(YorinColors.Night, YorinColors.Primary, Color(0xFF2A2B6E))) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(contentAlignment = Alignment.Center) {
                    Box(
                        Modifier
                            .size(168.dp)
                            .background(
                                Brush.radialGradient(listOf(YorinColors.Accent.copy(alpha = glow), Color.Transparent)),
                                CircleShape,
                            ),
                    )
                    YorinIcon(Modifier.size(108.dp).offset(y = (4 * float).dp))
                }
                YorinWordmark(color = YorinColors.Moon, modifier = Modifier.height(34.dp))
                Spacer(Modifier.height(8.dp))
                Text(
                    text = stringResource(MR.strings.yorin_pronunciation),
                    style = MaterialTheme.typography.labelLarge,
                    letterSpacing = 1.sp,
                    color = YorinColors.Moon,
                    modifier = Modifier.alpha(0.7f),
                )
            }
        }
        PageText(MR.strings.whats_new_52_brand_title, MR.strings.whats_new_52_brand)
        Text(
            text = stringResource(MR.strings.yorin_tagline),
            style = MaterialTheme.typography.titleMedium,
            fontStyle = FontStyle.Italic,
            color = MaterialTheme.colorScheme.primary,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 14.dp),
        )
    }
}

@Composable
private fun SameAppPage() {
    val kept = buildList {
        add(Triple(MaterialSymbols.Rounded.LocalLibrary, Color(0xFF34C759), MR.strings.whats_new_52_keep_library))
        add(Triple(MaterialSymbols.Rounded.Settings, Color(0xFF8E8E93), MR.strings.whats_new_52_keep_settings))
        add(Triple(MaterialSymbols.Rounded.Download, Color(0xFF007AFF), MR.strings.whats_new_52_keep_downloads))
        add(Triple(MaterialSymbols.Rounded.Sync, Color(0xFFFF9500), MR.strings.whats_new_52_keep_trackers))
        if (friendsConfigured) {
            add(Triple(MaterialSymbols.Rounded.Group, Color(0xFFAF52DE), MR.strings.whats_new_52_keep_friends))
        }
    }
    Column(
        modifier = Modifier.verticalScroll(rememberScrollState()).padding(top = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier.size(72.dp).background(YorinColors.Primary, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = MaterialSymbols.Rounded.Verified,
                contentDescription = null,
                tint = YorinColors.Accent,
                modifier = Modifier.size(38.dp),
            )
        }
        Spacer(Modifier.height(14.dp))
        PageText(MR.strings.whats_new_52_same_title, MR.strings.whats_new_52_same)
        GroupedSection(
            modifier = Modifier.padding(top = 16.dp),
            footer = stringResource(MR.strings.whats_new_52_updates),
        ) {
            kept.forEachIndexed { index, (icon, color, title) ->
                if (index > 0) GroupedDivider()
                GroupedRow(title = stringResource(title), icon = icon, iconColor = color, chevron = false)
            }
        }
    }
}
