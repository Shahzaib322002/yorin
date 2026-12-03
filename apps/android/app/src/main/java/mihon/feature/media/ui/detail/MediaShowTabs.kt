package mihon.feature.media.ui.detail

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.painter.ColorPainter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import coil3.compose.AsyncImage
import mihon.feature.media.core.AniListShowClient
import mihon.feature.media.core.ShowCharacter
import mihon.feature.media.core.ShowDate
import mihon.feature.media.core.ShowLink
import mihon.feature.media.core.ShowRelation
import mihon.feature.media.runtime.MediaDetail
import mihon.feature.media.tracking.tv.TvRec
import mihon.feature.media.ui.MediaPosterCell
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private val AvatarPlaceholder = ColorPainter(androidx.compose.ui.graphics.Color(0x1F888888))

/** Cast collapsed to the first [CAST_PREVIEW] until "Show all". */
const val CAST_PREVIEW = 10

/** Characters (with voice actors) from AniList, else Cinemeta's cast names. */
fun LazyListScope.castItems(
    characters: List<ShowCharacter>,
    names: List<String>,
    expanded: Boolean,
    onExpand: () -> Unit,
) {
    item(key = "castTop") { Box(Modifier.height(8.dp)) }
    if (characters.isNotEmpty()) {
        val shown = if (expanded) characters else characters.take(CAST_PREVIEW)
        items(shown, key = { "c" + it.person.id + "_" + (it.voiceActor?.id ?: 0) }) { CastRow(it) }
        if (!expanded && characters.size > CAST_PREVIEW) {
            item(key = "castMore") {
                ShowMoreButton(stringResource(MR.strings.media_cast_show_all, characters.size), onExpand)
            }
        }
    } else {
        items(names, key = { "n$it" }) { name ->
            Text(
                name,
                style = MaterialTheme.typography.bodyLarge,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
            )
        }
    }
}

@Composable
private fun CastRow(character: ShowCharacter) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(character.person.image, 48)
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            Text(
                character.person.name,
                style = MaterialTheme.typography.titleSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            roleLabel(character.role)?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        character.voiceActor?.let { actor ->
            Column(Modifier.padding(horizontal = 12.dp).weight(1f), horizontalAlignment = Alignment.End) {
                Text(
                    actor.name,
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.End,
                )
                Text(
                    stringResource(MR.strings.media_cast_japanese),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Avatar(actor.image, 40)
        }
    }
}

@Composable
private fun Avatar(url: String?, size: Int) {
    AsyncImage(
        model = url,
        contentDescription = null,
        placeholder = AvatarPlaceholder,
        error = AvatarPlaceholder,
        contentScale = ContentScale.Crop,
        modifier = Modifier.size(size.dp).clip(CircleShape).background(ShowFill),
    )
}

@Composable
private fun roleLabel(role: String?): String? = when (role) {
    "MAIN" -> stringResource(MR.strings.media_role_main)
    "SUPPORTING" -> stringResource(MR.strings.media_role_supporting)
    "BACKGROUND" -> stringResource(MR.strings.media_role_background)
    else -> role
}

@Composable
fun ShowMoreButton(label: String, onClick: () -> Unit) {
    Text(
        label,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurface,
        textAlign = TextAlign.Center,
        modifier = Modifier
            .padding(horizontal = 20.dp, vertical = 12.dp)
            .fillMaxWidth()
            .clip(CircleShape)
            .background(ShowFill)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(vertical = 12.dp),
    )
}

private const val MORE_COLUMNS = 3

/** "More like this" as a poster grid; [recs] is null while loading. */
fun LazyListScope.moreLikeItems(recs: List<TvRec>?, onOpen: (TvRec) -> Unit) {
    when {
        recs == null -> item(key = "moreLoading") {
            Box(Modifier.fillMaxWidth().padding(vertical = 40.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.5.dp)
            }
        }
        recs.isEmpty() -> item(key = "moreEmpty") {
            ShowEmptyLine(stringResource(MR.strings.media_more_like_this_empty))
        }
        else -> {
            val rows = recs.chunked(MORE_COLUMNS)
            item(key = "moreTop") { Box(Modifier.height(10.dp)) }
            items(rows.size, key = { "more$it" }) { index ->
                Row(
                    Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    rows[index].forEach { rec ->
                        MediaPosterCell(
                            title = rec.title,
                            cover = rec.poster,
                            subtitle = rec.year?.toString(),
                            onClick = { onOpen(rec) },
                            modifier = Modifier.weight(1f),
                        )
                    }
                    repeat(MORE_COLUMNS - rows[index].size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}

/** Related anime in story order; [resolving] shows a spinner on the one being looked up. */
fun LazyListScope.relationItems(relations: List<ShowRelation>, resolving: Long?, onOpen: (ShowRelation) -> Unit) {
    item(key = "relTop") { Box(Modifier.height(8.dp)) }
    items(relations, key = { "r" + it.anilistId + it.relation }) { relation ->
        RelationRow(relation, loading = resolving == relation.anilistId, onClick = { onOpen(relation) })
    }
}

@Composable
private fun RelationRow(relation: ShowRelation, loading: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, enabled = !loading, onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AsyncImage(
            model = relation.cover,
            contentDescription = null,
            placeholder = AvatarPlaceholder,
            error = AvatarPlaceholder,
            contentScale = ContentScale.Crop,
            modifier = Modifier.width(52.dp).height(74.dp).clip(RoundedCornerShape(6.dp)),
        )
        Column(Modifier.padding(start = 14.dp).weight(1f)) {
            Text(
                AniListShowClient.humanize(relation.relation).orEmpty(),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                relation.title,
                style = MaterialTheme.typography.titleSmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 2.dp),
            )
            val meta = listOfNotNull(
                AniListShowClient.humanize(relation.format),
                relation.year?.toString(),
                AniListShowClient.humanize(relation.status),
            ).joinToString(" · ")
            if (meta.isNotEmpty()) {
                Text(
                    meta,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
        }
        if (loading) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
    }
}

/** The Details tab: a card of facts, then tags, other titles and links (genres sit under the description). */
@OptIn(ExperimentalLayoutApi::class)
fun LazyListScope.detailItems(detail: MediaDetail?, info: ShowInfo?, sourceName: String?) {
    item(key = "facts") {
        val rows = detailRows(detail, info, sourceName)
        if (rows.isNotEmpty()) {
            ShowCard(Modifier.padding(top = 16.dp)) {
                rows.forEachIndexed { index, (label, value) ->
                    if (index > 0) {
                        HorizontalDivider(
                            modifier = Modifier.padding(start = 16.dp),
                            thickness = 0.5.dp,
                            color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f),
                        )
                    }
                    Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                        Text(
                            label,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(end = 16.dp),
                        )
                        Text(
                            value,
                            style = MaterialTheme.typography.bodyMedium,
                            textAlign = TextAlign.End,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
    val anilist = info?.anilist
    val tags = anilist?.tags.orEmpty().filter { !it.spoiler && it.rank >= 50 }.take(12).map { it.name }
    if (tags.isNotEmpty()) {
        item(key = "tags") { ChipSection(stringResource(MR.strings.media_details_tags), tags) }
    }
    val synonyms = listOfNotNull(anilist?.englishTitle) + anilist?.synonyms.orEmpty()
    if (synonyms.isNotEmpty()) {
        item(key = "synonyms") {
            Column {
                ShowSectionTitle(stringResource(MR.strings.media_details_synonyms))
                Text(
                    synonyms.distinct().joinToString("\n"),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 20.dp),
                )
            }
        }
    }
    val links = buildList {
        anilist?.siteUrl?.let { add(ShowLink("AniList", it)) }
        anilist?.malId?.let { add(ShowLink("MyAnimeList", "https://myanimelist.net/anime/$it")) }
        info?.cinemeta?.imdbId?.let { add(ShowLink("IMDb", "https://www.imdb.com/title/$it/")) }
        info?.tmdb?.let { tmdb ->
            val type = if (detail?.item?.type == "movie") "movie" else "tv"
            add(ShowLink("TMDB", "https://www.themoviedb.org/$type/${tmdb.tmdbId}"))
        }
        addAll(anilist?.links.orEmpty())
    }.distinctBy { it.url }
    if (links.isNotEmpty()) {
        item(key = "links") { LinkSection(links) }
    }
}

@Composable
private fun detailRows(detail: MediaDetail?, info: ShowInfo?, sourceName: String?): List<Pair<String, String>> {
    val anilist = info?.anilist
    val meta = info?.cinemeta
    val rows = mutableListOf<Pair<String, String?>>()
    rows += stringResource(MR.strings.media_details_watching_on) to sourceName
    if (anilist != null) {
        rows += stringResource(MR.strings.media_details_format) to AniListShowClient.humanize(anilist.format)
        rows += stringResource(MR.strings.media_details_episodes) to anilist.episodes?.toString()
        rows += stringResource(MR.strings.media_details_duration) to
            anilist.durationMinutes?.let { stringResource(MR.strings.media_minutes, it) }
        rows += stringResource(MR.strings.media_details_status) to AniListShowClient.humanize(anilist.status)
        rows += stringResource(MR.strings.media_details_season) to
            listOfNotNull(AniListShowClient.humanize(anilist.season), anilist.seasonYear?.toString())
                .joinToString(" ").ifEmpty { null }
        rows += stringResource(MR.strings.media_details_aired) to airedRange(anilist.startDate, anilist.endDate)
        rows += stringResource(MR.strings.media_details_studios) to anilist.studios.joinToString(", ").ifEmpty { null }
        rows += stringResource(MR.strings.media_details_source) to AniListShowClient.humanize(anilist.source)
        rows += stringResource(MR.strings.media_details_average) to anilist.averageScore?.let { "$it%" }
        rows += stringResource(MR.strings.media_details_mean) to anilist.meanScore?.let { "$it%" }
        rows += stringResource(MR.strings.media_details_native) to anilist.nativeTitle
    } else if (meta != null) {
        rows += stringResource(MR.strings.media_details_released) to meta.releaseInfo
        rows += stringResource(MR.strings.media_details_runtime) to meta.runtime
        rows += stringResource(MR.strings.media_details_certification) to info?.tmdb?.certification
        rows += stringResource(MR.strings.media_details_network) to
            info?.tmdb?.networks?.joinToString(", ")?.ifEmpty { null }
        rows += stringResource(MR.strings.media_details_director) to meta.directors.joinToString(", ").ifEmpty { null }
        rows +=
            stringResource(MR.strings.media_details_writers) to meta.writers.take(3).joinToString(", ").ifEmpty { null }
        rows += stringResource(MR.strings.media_details_country) to meta.country
        rows += stringResource(MR.strings.media_details_imdb) to meta.imdbRating?.let { formatRating(it) }
        rows += "TMDB" to info?.tmdb?.rating?.let { formatRating(it) }
        rows += stringResource(MR.strings.media_details_awards) to meta.awards
    }
    if (anilist == null) {
        rows += stringResource(MR.strings.media_details_status) to detail?.status?.takeIf { meta == null }
        rows += stringResource(MR.strings.media_details_studios) to
            detail?.studios?.joinToString(", ")?.ifEmpty { null }
        rows += stringResource(MR.strings.media_details_format) to detail?.item?.type?.takeIf { meta == null }
    }
    return rows.mapNotNull { (label, value) -> value?.takeIf { it.isNotBlank() }?.let { label to it } }
        .distinctBy { it.first }
}

private fun airedRange(start: ShowDate?, end: ShowDate?): String? {
    val from = start?.let(::formatDate) ?: return null
    val to = end?.let(::formatDate)
    return if (to == null || to == from) from else "$from – $to"
}

private fun formatDate(date: ShowDate): String {
    if (date.month == null) return date.year.toString()
    if (date.day == null) return "${date.month}/${date.year}"
    return LocalDate.of(date.year, date.month, date.day).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChipSection(title: String, labels: List<String>) {
    Column {
        ShowSectionTitle(title)
        FlowRow(
            modifier = Modifier.padding(horizontal = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            labels.forEach { Chip(it) }
        }
    }
}

@Composable
private fun Chip(label: String, onClick: (() -> Unit)? = null) {
    Text(
        text = label,
        style = MaterialTheme.typography.labelLarge,
        fontWeight = FontWeight.Normal,
        modifier = Modifier
            .clip(CircleShape)
            .background(ShowFill)
            .then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier)
            .padding(horizontal = 12.dp, vertical = 7.dp),
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LinkSection(links: List<ShowLink>) {
    val context = LocalContext.current
    Column {
        ShowSectionTitle(stringResource(MR.strings.media_details_links))
        FlowRow(
            modifier = Modifier.padding(horizontal = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            links.forEach { link ->
                Chip(link.site) {
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, link.url.toUri())) }
                }
            }
        }
    }
}
