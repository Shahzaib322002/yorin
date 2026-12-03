package eu.kanade.presentation.player

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import eu.kanade.tachiyomi.ui.player.SubtitleOutline
import eu.kanade.tachiyomi.ui.player.SubtitleStyle
import eu.kanade.tachiyomi.ui.player.SubtitleWeight
import mihon.feature.media.core.SubtitleCue
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.util.collectAsState
import kotlin.math.roundToInt

/**
 * The subtitle style sheet with a live preview: size, weight, colour, background opacity, outline and vertical
 * position. Used in the player (glass theme) and in Settings → Watching (app theme), so it takes its colours from
 * the current [MaterialTheme].
 */
@Composable
fun SubtitleStyleEditor(preferences: PlayerPreferences, modifier: Modifier = Modifier) {
    val size by preferences.subtitleSize.collectAsState()
    val weight by preferences.subtitleWeight.collectAsState()
    val color by preferences.subtitleColor.collectAsState()
    val opacity by preferences.subtitleBackgroundOpacity.collectAsState()
    val outline by preferences.subtitleOutline.collectAsState()
    val vertical by preferences.subtitleVerticalPercent.collectAsState()
    val style = SubtitleStyle(size, weight, color, opacity, outline, vertical)

    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SubtitlePreview(style)
        LabeledSlider(stringResource(MR.strings.player_subtitle_size), "$size%", size, 50..200, 10) {
            preferences.subtitleSize.set(it)
        }
        Label(stringResource(MR.strings.player_subtitle_weight))
        StyleSegments(
            options = listOf(
                SubtitleWeight.REGULAR to stringResource(MR.strings.player_subtitle_weight_regular),
                SubtitleWeight.MEDIUM to stringResource(MR.strings.player_subtitle_weight_medium),
                SubtitleWeight.BOLD to stringResource(MR.strings.player_subtitle_weight_bold),
            ),
            selected = weight,
            onSelect = preferences.subtitleWeight::set,
        )
        Label(stringResource(MR.strings.player_subtitle_color))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.padding(vertical = 4.dp)) {
            SubtitleStyle.SUBTITLE_COLORS.forEach { swatch ->
                val on = swatch == color
                Box(
                    Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(Color(swatch))
                        .border(
                            width = if (on) 3.dp else 1.dp,
                            color = if (on) MaterialTheme.colorScheme.primary else Color.Black.copy(alpha = 0.2f),
                            shape = CircleShape,
                        )
                        .clickable { preferences.subtitleColor.set(swatch) }
                        .semantics {
                            selected = on
                            contentDescription = "#%06X".format(swatch and 0xFFFFFF)
                        },
                )
            }
        }
        LabeledSlider(stringResource(MR.strings.player_subtitle_background), "$opacity%", opacity, 0..100, 10) {
            preferences.subtitleBackgroundOpacity.set(it)
        }
        Label(stringResource(MR.strings.player_subtitle_outline))
        StyleSegments(
            options = listOf(
                SubtitleOutline.NONE to stringResource(MR.strings.player_subtitle_outline_none),
                SubtitleOutline.SOFT to stringResource(MR.strings.player_subtitle_outline_soft),
                SubtitleOutline.OUTLINE to stringResource(MR.strings.player_subtitle_outline_outline),
                SubtitleOutline.SHADOW to stringResource(MR.strings.player_subtitle_outline_shadow),
            ),
            selected = outline,
            onSelect = preferences.subtitleOutline::set,
        )
        LabeledSlider(stringResource(MR.strings.player_subtitle_position), "$vertical%", vertical, 0..40, 2) {
            preferences.subtitleVerticalPercent.set(it)
        }
    }
}

/** A dark 16:9 frame with two sample lines in [style]. */
@Composable
fun SubtitlePreview(style: SubtitleStyle, modifier: Modifier = Modifier) {
    val sample = stringResource(MR.strings.player_subtitle_sample)
    val cues = remember(sample) { listOf(SubtitleCue(0, 1, sample)) }
    Box(
        modifier
            .fillMaxWidth()
            .aspectRatio(16f / 9f)
            .clip(RoundedCornerShape(12.dp))
            .background(Brush.verticalGradient(listOf(Color(0xFF3A4A5C), Color(0xFF1B2330), Color(0xFF0E1218)))),
    ) {
        SubtitleOverlay(cues, style, scale = 0.8f, bottomInset = 12.dp)
    }
}

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 6.dp))
}

@Composable
private fun LabeledSlider(
    title: String,
    value: String,
    current: Int,
    range: IntRange,
    step: Int,
    onChange: (Int) -> Unit,
) {
    Column(Modifier.padding(top = 6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
            Text(value, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Slider(
            value = current.toFloat(),
            onValueChange = { onChange(((it / step).roundToInt() * step).coerceIn(range)) },
            valueRange = range.first.toFloat()..range.last.toFloat(),
        )
    }
}

@Composable
private fun <T> StyleSegments(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.onSurface.copy(alpha = 0.08f))
            .padding(2.dp),
    ) {
        options.forEach { (value, label) ->
            val on = value == selected
            Text(
                text = label,
                fontSize = 13.sp,
                fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                color = if (on) colors.surface else colors.onSurface,
                maxLines = 1,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (on) colors.onSurface else Color.Transparent)
                    .clickable { onSelect(value) }
                    .padding(vertical = 8.dp),
            )
        }
    }
}
