package mihon.feature.media.ui.detail

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import mihon.app.di.appGraph
import mihon.feature.media.core.MediaLanguage
import mihon.feature.media.core.MediaStream
import mihon.feature.media.core.StreamKind
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors

/** The add-ons' logos by name, for the group headers (sources that aren't add-ons have none). */
@Composable
fun rememberAddonLogos(): Map<String, String?> {
    val addons by LocalContext.current.appGraph.stremioAddonManager.addons.collectAsState()
    return remember(addons) { addons.orEmpty().associate { it.name to it.manifest.logo } }
}

/** A small capsule: "P2P" (orange), "TB ⚡" (green), Sub / Dub, "Failed" (red). */
@Composable
fun StreamChip(text: String, color: Color, fontSize: TextUnit = 11.sp) {
    BasicText(
        text = text,
        style = TextStyle(color = color, fontSize = fontSize, fontWeight = FontWeight.Bold),
        maxLines = 1,
        modifier = Modifier
            .background(color.copy(alpha = 0.16f), CircleShape)
            .padding(horizontal = 7.dp, vertical = 2.dp),
    )
}

/** "🇬🇧 🇮🇹 · Japanese · 1.4 GB · 52 seeders"; null when the stream says none of it. */
@Composable
fun streamFactsLine(facts: StreamGroups.Facts): String? {
    val context = LocalContext.current
    return listOfNotNull(
        facts.flags,
        facts.audioLang?.let(MediaLanguage::displayName),
        facts.sizeBytes?.let { Formatter.formatShortFileSize(context, it) },
        facts.seeders?.let { stringResource(MR.strings.torrent_seeders, it) },
    ).joinToString(" · ").ifEmpty { null }
}

/** The chips after a stream's quality: Sub / Dub, TorBox, P2P, and Failed in the player. */
@Composable
fun StreamChips(stream: MediaStream, neutral: Color, failed: Boolean = false, fontSize: TextUnit = 11.sp) {
    when (stream.kind) {
        StreamKind.SUB -> StreamChip(stringResource(MR.strings.player_sub), neutral, fontSize)
        StreamKind.DUB -> StreamChip(stringResource(MR.strings.player_dub), neutral, fontSize)
        else -> Unit
    }
    stream.debrid?.let { StreamChip("${it.service} ⚡", IosColors.Green, fontSize) }
    if (stream.torrent != null) StreamChip("P2P", IosColors.Orange, fontSize)
    if (failed) StreamChip(stringResource(MR.strings.player_failed_stream), IosColors.Red, fontSize)
}

/**
 * A stream row's text, as on iOS and the desktop: the quality with its chips, then flags, language, size and
 * seeders, then the release name.
 */
@Composable
fun StreamRowText(
    stream: MediaStream,
    primary: Color,
    secondary: Color,
    modifier: Modifier = Modifier,
    failed: Boolean = false,
    selected: Boolean = false,
    large: Boolean = false,
) {
    val facts = remember(stream) { StreamGroups.facts(stream) }
    val lineSize = if (large) 16.sp else 12.sp
    Column(modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            BasicText(
                text = stream.quality ?: stringResource(MR.strings.media_auto_quality),
                style = TextStyle(
                    color = primary,
                    fontSize = if (large) 22.sp else 17.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                ),
                maxLines = 1,
            )
            StreamChips(stream, secondary, failed, if (large) 14.sp else 11.sp)
        }
        streamFactsLine(facts)?.let {
            BasicText(
                it,
                style = TextStyle(color = primary.copy(alpha = 0.8f), fontSize = lineSize),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        facts.release?.let {
            BasicText(
                it,
                style = TextStyle(color = secondary, fontSize = lineSize),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
