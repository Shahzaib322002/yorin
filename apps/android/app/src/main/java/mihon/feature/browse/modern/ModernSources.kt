package mihon.feature.browse.modern

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.browse.components.iosChipColors
import mihon.feature.sourcehealth.SourceHealthStatus
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.roundedfilled.Keep
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.card

/** A source or add-on in the pinned strip and the sources grid. */
@Immutable
data class SourceTileItem(
    val id: String,
    val name: String,
    val lang: String?,
    /** "English · JS" in the grid. */
    val caption: String? = null,
    val pinned: Boolean = false,
    val lastUsed: Boolean = false,
    val health: SourceHealthStatus? = null,
    /** Manga Customize: the source has a shelf. */
    val shelf: Boolean = false,
) {
    val tile: SourceTile get() = SourceTile(id, name, lang)
}

/** Draws a tile's icon; manga, anime sources and add-ons each load theirs differently. */
typealias SourceIconSlot = @Composable (SourceTileItem, Modifier) -> Unit

/** The quick strip: last used, then pinned; More (+) at the end. Tiles sharing a name get a language badge. */
@Composable
fun PinnedStrip(
    tiles: List<SourceTileItem>,
    accent: Color,
    icon: SourceIconSlot,
    onOpen: (SourceTileItem) -> Unit,
    onMore: () -> Unit,
) {
    val badges = BrowseLayoutLogic.languageBadges(tiles.map { it.tile })
    val size = (64 * LocalDensity.current.fontScale.coerceIn(1f, 1.4f)).dp
    LazyRow(
        contentPadding = PaddingValues(horizontal = ModernMetrics.Gutter),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        items(tiles, key = { it.id + if (it.lastUsed) "-last" else "" }) { tile ->
            val badge = badges[tile.id]
            val language = tile.lang?.let { languageName(it) }
            Column(
                Modifier
                    .width(size + 8.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(role = Role.Button) { onOpen(tile) }
                    .semantics(mergeDescendants = true) {
                        contentDescription =
                            listOfNotNull(tile.name, language.takeIf { badge != null }).joinToString(", ")
                    },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(Modifier.size(size)) {
                    icon(tile, Modifier.size(size).clip(RoundedCornerShape(percent = 22)))
                    if (tile.pinned) {
                        Box(
                            Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = 4.dp, y = (-4).dp)
                                .size(20.dp)
                                .clip(CircleShape)
                                .background(accent),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                MaterialSymbols.RoundedFilled.Keep,
                                null,
                                tint = Color.White,
                                modifier = Modifier.size(13.dp),
                            )
                        }
                    }
                    if (badge != null) LanguageBadge(badge, Modifier.align(Alignment.BottomEnd))
                }
                Spacer(Modifier.height(4.dp))
                Text(
                    tile.name,
                    style = MaterialTheme.typography.labelMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
                if (tile.lastUsed) {
                    Text(
                        stringResource(MR.strings.last_used_source),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = accent,
                        maxLines = 1,
                    )
                }
            }
        }
        item(key = "more") {
            Column(
                Modifier
                    .width(size + 8.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(role = Role.Button, onClick = onMore),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(
                    Modifier
                        .size(size)
                        .clip(RoundedCornerShape(percent = 22))
                        .border(BorderStroke(1.dp, accent.copy(alpha = 0.5f)), RoundedCornerShape(percent = 22)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(MaterialSymbols.Rounded.Add, null, tint = accent, modifier = Modifier.size(28.dp))
                }
                Spacer(Modifier.height(4.dp))
                Text(stringResource(MR.strings.label_more), style = MaterialTheme.typography.labelMedium)
            }
        }
    }
}

@Composable
private fun LanguageBadge(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.Bold,
        color = Color.White,
        maxLines = 1,
        modifier = modifier
            .offset(x = 3.dp, y = 3.dp)
            .clip(RoundedCornerShape(5.dp))
            .background(Color.Black.copy(alpha = 0.72f))
            .padding(horizontal = 4.dp, vertical = 1.dp),
    )
}

/** The display name of a source language code; "all" and "multi" read as one word. */
@Composable
fun languageName(lang: String): String = when (lang) {
    "", "all", "multi" -> stringResource(MR.strings.browse_language_all)
    "other" -> stringResource(MR.strings.other_source)
    else -> java.util.Locale.forLanguageTag(lang).let { locale ->
        locale.getDisplayName(locale).replaceFirstChar { it.titlecase(locale) }.ifBlank { lang }
    }
}

/**
 * The sources grid as list items: a header with the count, language chips, then two columns of cards (one at large
 * font sizes). Each row is its own lazy item, so hundreds of sources don't compose at once.
 */
fun LazyListScope.sourcesGrid(
    key: String,
    title: StringResource,
    tiles: List<SourceTileItem>,
    languages: List<String>,
    selectedLanguage: String?,
    columns: Int,
    accent: Color,
    icon: SourceIconSlot,
    onLanguage: (String?) -> Unit,
    onOpen: (SourceTileItem) -> Unit,
    onLongClick: ((SourceTileItem) -> Unit)? = null,
) {
    item(key = "$key:header", contentType = "header") {
        Column {
            Text(
                stringResource(title),
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(horizontal = ModernMetrics.Gutter),
            )
            Text(
                pluralStringResource(MR.plurals.browse_installed, tiles.size, tiles.size),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = ModernMetrics.Gutter),
            )
            if (languages.size > 1) {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = ModernMetrics.Gutter),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.padding(top = 10.dp),
                ) {
                    // A source language can itself be "all" (multi-language sources), so the chip keys are prefixed.
                    item(key = "chip:any") {
                        FilterChip(
                            selected = selectedLanguage == null,
                            onClick = { onLanguage(null) },
                            label = { Text(stringResource(MR.strings.all)) },
                            shape = CircleShape,
                            border = null,
                            colors = iosChipColors(),
                        )
                    }
                    items(languages, key = { "chip:lang:$it" }) { lang ->
                        FilterChip(
                            selected = selectedLanguage == lang,
                            onClick = { onLanguage(lang) },
                            label = { Text(languageName(lang)) },
                            shape = CircleShape,
                            border = null,
                            colors = iosChipColors(),
                        )
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
    val shown = if (selectedLanguage == null) tiles else tiles.filter { (it.lang ?: "") == selectedLanguage }
    shown.chunked(columns).forEach { row ->
        item(key = "$key:${row.first().id}", contentType = "sourceRow") {
            Row(
                Modifier
                    .padding(horizontal = ModernMetrics.Gutter)
                    .padding(bottom = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                row.forEach { tile ->
                    SourceCard(tile, accent, icon, onOpen, onLongClick, Modifier.weight(1f))
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SourceCard(
    tile: SourceTileItem,
    accent: Color,
    icon: SourceIconSlot,
    onOpen: (SourceTileItem) -> Unit,
    onLongClick: ((SourceTileItem) -> Unit)?,
    modifier: Modifier,
) {
    Row(
        modifier
            .clip(RoundedCornerShape(ModernMetrics.CardRadius))
            .background(MaterialTheme.colorScheme.card)
            .combinedClickable(onClick = { onOpen(tile) }, onLongClick = onLongClick?.let { { it(tile) } })
            .heightIn(min = 60.dp)
            .padding(horizontal = 10.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(38.dp)) {
            icon(tile, Modifier.size(38.dp).clip(RoundedCornerShape(percent = 22)))
            healthColor(tile.health)?.let { color ->
                Box(
                    Modifier
                        .align(Alignment.BottomEnd)
                        .offset(x = 2.dp, y = 2.dp)
                        .size(11.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.card)
                        .padding(1.5.dp)
                        .clip(CircleShape)
                        .background(color),
                )
            }
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                tile.name,
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            (tile.caption ?: tile.lang?.let { languageName(it) })?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (tile.pinned) {
            Icon(MaterialSymbols.RoundedFilled.Keep, null, tint = accent, modifier = Modifier.size(16.dp))
        }
    }
}

private fun healthColor(status: SourceHealthStatus?): Color? = when (status) {
    SourceHealthStatus.Healthy -> IosColors.Green
    SourceHealthStatus.Degraded -> IosColors.Orange
    SourceHealthStatus.Failing, SourceHealthStatus.NeedsCloudflare, SourceHealthStatus.Dead -> IosColors.Red
    SourceHealthStatus.Unknown, null -> null
}

/** Columns of the sources grid: one at accessibility font sizes. */
@Composable
fun sourceGridColumns(): Int = if (LocalDensity.current.fontScale >= 1.5f) 1 else 2

/** An add-on or media source icon; its initial on an accent tile while it loads, or when there's none. */
@Composable
fun LetterIcon(name: String, model: Any?, accent: Color, modifier: Modifier) {
    var loaded by remember(model) { mutableStateOf(false) }
    Box(modifier.background(if (loaded) Color.Transparent else accent), contentAlignment = Alignment.Center) {
        if (!loaded) {
            Text(
                name.take(1).uppercase(),
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = Color.White,
            )
        }
        if (model != null) {
            AsyncImage(
                model = model,
                contentDescription = null,
                onSuccess = { loaded = true },
                modifier = Modifier.matchParentSize(),
            )
        }
    }
}
