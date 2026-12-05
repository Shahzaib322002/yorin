package mihon.feature.media.ui.detail

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import eu.kanade.presentation.manga.components.MangaCover
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import mihon.icons.materialsymbols.roundedfilled.Star
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.card
import tachiyomi.presentation.core.theme.readableAccent
import tachiyomi.presentation.core.util.secondaryItemAlpha
import tachiyomi.presentation.core.util.tvInitialFocus
import java.util.Locale

/** The show page's tabs, in order. A tab without content is left out. */
enum class ShowTab { EPISODES, MORE_LIKE_THIS, CAST, RELATIONS, DETAILS }

/** The manga page's card fill, for cards, chips and avatars. */
val ShowFill: Color @Composable get() = MaterialTheme.colorScheme.card

/** One fact line under the title: an icon and its text. */
data class ShowFact(val icon: ImageVector, val text: String)

/** A tile in the action row, like the manga page's: icon over a caption, filled with the accent when on. */
data class ShowAction(
    val label: String,
    val icon: ImageVector,
    val filled: Boolean = false,
    val onLongClick: (() -> Unit)? = null,
    val onClick: () -> Unit,
)

/**
 * The header of every kind, laid out like the manga page's: the art, blurred, runs edge to edge behind the status bar
 * and the top bar and fades into the page, with the poster and the kind, title and fact lines beside it, top-aligned.
 */
@Composable
fun ShowHero(
    kind: ShowKind,
    title: String,
    cover: String?,
    backdrop: String?,
    facts: List<ShowFact>,
    rating: Pair<Double, String>?,
    topPadding: Dp,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
) {
    Box(modifier.fillMaxWidth()) {
        HeroArt(url = backdrop ?: cover, modifier = Modifier.matchParentSize())
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, top = topPadding + 16.dp, end = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            MangaCover.Book(
                data = cover,
                contentDescription = title,
                modifier = Modifier
                    .sizeIn(maxWidth = 118.dp)
                    .shadow(8.dp, RoundedCornerShape(8.dp)),
            )
            Column(Modifier.weight(1f)) {
                KindLabel(kind)
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold),
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
                subtitle?.let {
                    Text(
                        text = it,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(bottom = 4.dp),
                    )
                }
                facts.forEach { FactLine(it) }
                rating?.let { (value, from) -> RatingLine(value, from, Modifier.padding(top = 4.dp)) }
            }
        }
    }
}

/** The art behind the header, blurred and fading into the page as on the manga page. */
@Composable
private fun HeroArt(url: String?, modifier: Modifier = Modifier) {
    val background = MaterialTheme.colorScheme.background
    val dark = background.luminance() < 0.5f
    AsyncImage(
        model = url,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        modifier = modifier
            .drawWithContent {
                drawContent()
                drawRect(
                    brush = Brush.verticalGradient(
                        0f to background.copy(alpha = 0.15f),
                        0.55f to background.copy(alpha = 0.35f),
                        1f to background,
                    ),
                )
            }
            .blur(18.dp)
            .alpha(if (dark) 0.5f else 0.45f),
    )
}

/** "ANIME", "TV SERIES" or "MOVIE" in the kind's accent over the title. */
@Composable
fun KindLabel(kind: ShowKind, modifier: Modifier = Modifier) {
    Text(
        text = stringResource(kind.label).uppercase(Locale.getDefault()),
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 1.2.sp,
        color = MaterialTheme.colorScheme.readableAccent(MaterialTheme.colorScheme.background),
        modifier = modifier,
    )
}

@Composable
private fun FactLine(fact: ShowFact) {
    Row(
        modifier = Modifier.secondaryItemAlpha().padding(vertical = 1.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(fact.icon, null, modifier = Modifier.padding(end = 6.dp).size(16.dp))
        Text(
            fact.text,
            style = MaterialTheme.typography.bodyMedium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun RatingLine(value: Double, from: String, modifier: Modifier = Modifier) {
    val description = stringResource(MR.strings.media_rating_from, from) + " " + formatRating(value)
    Row(
        modifier = modifier.semantics(mergeDescendants = true) { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(MaterialSymbols.RoundedFilled.Star, null, tint = IosColors.Yellow, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(6.dp))
        Text(formatRating(value), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.width(6.dp))
        Text(from, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A movie's ratings side by side: "★ 8.0 IMDb   ★ 7.8 TMDB". */
@Composable
fun RatingPills(ratings: List<Pair<Double, String>>, modifier: Modifier = Modifier) {
    if (ratings.isEmpty()) return
    Row(modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ratings.forEach { (value, from) ->
            RatingLine(
                value,
                from,
                Modifier
                    .clip(CircleShape)
                    .background(ShowFill)
                    .padding(horizontal = 10.dp, vertical = 6.dp),
            )
        }
    }
}

/** "8.6"; one decimal, the locale's separator. */
fun formatRating(value: Double): String = String.format(Locale.getDefault(), "%.1f", value)

/** "This is an anime · Move to Anime": a library title saved as TV or a movie that AniList knows as anime. */
@Composable
fun MoveToAnimeLine(onMove: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 16.dp, top = 10.dp, end = 16.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.card)
            .padding(start = 14.dp, end = 6.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = stringResource(MR.strings.media_is_anime),
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.weight(1f),
        )
        androidx.compose.material3.TextButton(onClick = onMove) {
            Text(
                stringResource(MR.strings.media_move_to_anime),
                color = IosColors.Pink,
                fontWeight = FontWeight.SemiBold,
            )
        }
    }
}

/** The manga page's action row: equal tiles, the accent fill marking what is on. */
@Composable
fun ShowActionRow(actions: List<ShowAction>, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier.padding(start = 16.dp, top = 14.dp, end = 16.dp, bottom = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        actions.forEach { ActionTile(it) }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RowScope.ActionTile(action: ShowAction) {
    val haptic = LocalHapticFeedback.current
    val colors = MaterialTheme.colorScheme
    val content = if (action.filled) colors.onPrimary else colors.readableAccent()
    Column(
        modifier = Modifier
            .weight(1f)
            .clip(RoundedCornerShape(12.dp))
            .background(if (action.filled) colors.primary else colors.card)
            .combinedClickable(
                role = Role.Button,
                onClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.VirtualKey)
                    action.onClick()
                },
                onLongClick = action.onLongClick,
            )
            .padding(horizontal = 4.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(action.icon, null, tint = content, modifier = Modifier.size(24.dp))
        Spacer(Modifier.height(4.dp))
        Text(
            text = action.label,
            color = content,
            style = MaterialTheme.typography.labelSmall,
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** A movie's one big button: Play, or Resume with the time left and a progress line along its foot. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MoviePlayButton(
    label: String,
    caption: String?,
    progress: Float,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    val colors = MaterialTheme.colorScheme
    Box(
        modifier
            .padding(start = 16.dp, end = 16.dp, top = 16.dp)
            .fillMaxWidth()
            .height(54.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(colors.primary)
            .then(tvInitialFocus())
            .combinedClickable(
                role = Role.Button,
                onClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                    onClick()
                },
                onLongClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLongClick()
                },
            ),
    ) {
        Row(Modifier.align(Alignment.Center), verticalAlignment = Alignment.CenterVertically) {
            Icon(
                MaterialSymbols.RoundedFilled.PlayArrow,
                null,
                tint = colors.onPrimary,
                modifier = Modifier.size(26.dp),
            )
            Spacer(Modifier.width(6.dp))
            Text(label, style = MaterialTheme.typography.titleMedium, color = colors.onPrimary)
            if (caption != null) {
                Text(
                    "  ·  $caption",
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onPrimary.copy(alpha = 0.75f),
                )
            }
        }
        if (progress > 0f) {
            Box(
                Modifier
                    .align(Alignment.BottomStart)
                    .fillMaxWidth(progress.coerceIn(0f, 1f))
                    .height(3.dp)
                    .background(colors.onPrimary.copy(alpha = 0.45f)),
            )
        }
    }
}

/** A movie's tagline, quiet and italic. */
@Composable
fun Tagline(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        fontStyle = FontStyle.Italic,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier.padding(start = 20.dp, end = 20.dp, top = 14.dp),
    )
}

/** Genres as the manga page's capsules: accent text on a faint accent fill. */
@Composable
fun GenreChips(genres: List<String>, modifier: Modifier = Modifier) {
    if (genres.isEmpty()) return
    LazyRow(
        modifier = modifier.padding(top = 12.dp),
        contentPadding = PaddingValues(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        items(genres) { genre ->
            Text(
                text = genre,
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.readableAccent(MaterialTheme.colorScheme.background),
                modifier = Modifier
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f))
                    .padding(horizontal = 10.dp, vertical = 5.dp),
            )
        }
    }
}

/** Three lines with a quiet "More" that expands in place. */
@Composable
fun ShowDescription(text: String, modifier: Modifier = Modifier) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    Column(
        modifier
            .padding(horizontal = 16.dp)
            .padding(top = 14.dp)
            .animateContentSize()
            .clickable(onClickLabel = stringResource(MR.strings.media_show_more)) { expanded = !expanded },
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.secondaryItemAlpha(),
            maxLines = if (expanded) Int.MAX_VALUE else 3,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            stringResource(if (expanded) MR.strings.media_show_less else MR.strings.media_show_more),
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.readableAccent(MaterialTheme.colorScheme.background),
            modifier = Modifier.padding(top = 4.dp),
        )
    }
}

/** Text tabs with a short accent underline under the selected one; opaque [background] while pinned. */
@Composable
fun ShowTabBar(tabs: List<ShowTab>, selected: ShowTab, onSelect: (ShowTab) -> Unit, background: Color) {
    val haptic = LocalHapticFeedback.current
    Column(Modifier.fillMaxWidth().background(background)) {
        Row(Modifier.padding(horizontal = 8.dp).padding(top = 4.dp)) {
            tabs.forEach { tab ->
                val isSelected = tab == selected
                val underline by animateDpAsState(if (isSelected) 22.dp else 0.dp, label = "tabUnderline")
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(role = Role.Tab) {
                            if (!isSelected) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                            onSelect(tab)
                        }
                        .semantics { this.selected = isSelected }
                        .padding(top = 10.dp, bottom = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(
                        text = stringResource(tab.label),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        color = MaterialTheme.colorScheme.run { if (isSelected) onSurface else onSurfaceVariant },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Box(
                        Modifier
                            .padding(top = 6.dp)
                            .width(underline)
                            .height(2.5.dp)
                            .clip(CircleShape)
                            .background(MaterialTheme.colorScheme.primary),
                    )
                }
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.1f))
    }
}

private val ShowTab.label
    get() = when (this) {
        ShowTab.EPISODES -> MR.strings.media_tab_episodes
        ShowTab.MORE_LIKE_THIS -> MR.strings.tv_more_like_this
        ShowTab.CAST -> MR.strings.media_tab_cast
        ShowTab.RELATIONS -> MR.strings.media_tab_relations
        ShowTab.DETAILS -> MR.strings.media_tab_details
    }

/** A rounded card for grouped rows. */
@Composable
fun ShowCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = modifier
            .padding(horizontal = 16.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(ShowFill),
        content = content,
    )
}

/** A small section title inside a tab. */
@Composable
fun ShowSectionTitle(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleSmall,
        fontWeight = FontWeight.SemiBold,
        modifier = modifier.padding(start = 20.dp, end = 20.dp, top = 22.dp, bottom = 10.dp),
    )
}

/** A centred quiet line for an empty tab. */
@Composable
fun ShowEmptyLine(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
        modifier = modifier.fillMaxWidth().padding(vertical = 40.dp, horizontal = 20.dp),
    )
}
