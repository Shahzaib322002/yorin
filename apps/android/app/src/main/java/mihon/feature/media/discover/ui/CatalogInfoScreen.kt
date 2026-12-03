package mihon.feature.media.discover.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import coil3.compose.AsyncImage
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.manga.components.MangaCover
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.core.AniListAiring
import mihon.feature.media.discover.CatalogMatch
import mihon.feature.media.discover.CatalogMedia
import mihon.feature.media.discover.CatalogSeason
import mihon.feature.media.ui.MediaChips
import mihon.feature.media.ui.detail.MediaDetailScreen
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import mihon.icons.materialsymbols.rounded.Search
import mihon.icons.materialsymbols.roundedfilled.PlayArrow
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/**
 * An AniList title on its own: what it is, and how to watch it. Opened from ⓘ, or when no installed source has the
 * title. "Matched on X · Change" lets the user fix or pick the source.
 */
class CatalogInfoScreen(private val media: CatalogMedia) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val graph = context.appGraph
        val scope = rememberCoroutineScope()
        val actions = rememberCatalogActions()
        var picking by rememberSaveable { mutableStateOf(false) }
        var revision by remember { mutableIntStateOf(0) }

        val full by produceState(media) {
            value = runCatching { graph.aniListCatalogClient.media(media.id) }.getOrNull() ?: media
        }
        val match by produceState<Result<CatalogMatch?>?>(null, revision) {
            value = runCatching { graph.catalogMatcher.match(media) }
        }
        val open: (CatalogMatch) -> Unit = {
            navigator.push(MediaDetailScreen(it.sourceId, it.url, it.title, it.cover ?: media.cover))
        }

        Box(
            Modifier
                .fillMaxSize()
                .background(MaterialTheme.colorScheme.background),
        ) {
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .navigationBarsPadding()
                    .padding(bottom = 24.dp),
            ) {
                Header(full)
                Column(Modifier.padding(horizontal = 20.dp)) {
                    Spacer(Modifier.height(16.dp))
                    val current = match
                    when {
                        current == null -> Row(verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                            Spacer(Modifier.width(10.dp))
                            Text(
                                stringResource(MR.strings.discover_finding),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        current.getOrNull() != null -> {
                            val found = current.getOrNull()!!
                            Button(onClick = { open(found) }, modifier = Modifier.fillMaxWidth().height(48.dp)) {
                                Icon(MaterialSymbols.RoundedFilled.PlayArrow, null)
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(MR.strings.discover_watch))
                            }
                            MatchedOnLine(found.sourceName) { picking = true }
                        }
                        else -> {
                            Text(
                                stringResource(MR.strings.discover_not_on_sources),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            Spacer(Modifier.height(10.dp))
                            Button(onClick = { picking = true }, modifier = Modifier.fillMaxWidth().height(48.dp)) {
                                Icon(MaterialSymbols.Rounded.Search, null)
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(MR.strings.discover_find_on_sources))
                            }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    FilledTonalButton(
                        onClick = { actions.addToPlan(media) },
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                    ) {
                        Icon(MaterialSymbols.Rounded.Add, null)
                        Spacer(Modifier.width(6.dp))
                        Text(stringResource(MR.strings.discover_add_plan_to_watch))
                    }
                    Details(full)
                }
            }
            AppBar(title = null, backgroundColor = Color.Transparent, navigateUp = navigator::pop)
        }

        if (picking) {
            MatchSearchSheet(
                media = media,
                onDismissRequest = { picking = false },
                onPick = { source, item ->
                    picking = false
                    scope.launch {
                        graph.catalogMatcher.choose(media, source.id, item.url)
                        revision++
                        navigator.push(MediaDetailScreen(source.id, item.url, item.title, item.cover))
                    }
                },
            )
        }
    }
}

@Composable
private fun Header(media: CatalogMedia) {
    Box(Modifier.fillMaxWidth()) {
        AsyncImage(
            model = media.banner ?: media.cover,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .fillMaxWidth()
                .height(HEADER_HEIGHT)
                .let { if (media.banner == null) it.blur(24.dp) else it },
        )
        Box(
            Modifier
                .fillMaxWidth()
                .height(HEADER_HEIGHT)
                .background(
                    Brush.verticalGradient(
                        // A light scrim at the top keeps the status bar and back button readable on bright banners.
                        0f to Color.Black.copy(alpha = 0.35f),
                        0.3f to Color.Transparent,
                        0.55f to Color.Transparent,
                        1f to MaterialTheme.colorScheme.background,
                    ),
                ),
        )
        Row(
            modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 150.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            MangaCover.Book(data = media.cover, modifier = Modifier.width(108.dp), contentDescription = media.title)
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f).padding(bottom = 4.dp)) {
                Text(
                    media.title,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
                media.subtitle?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.height(4.dp))
                Text(
                    infoFacts(media),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun infoFacts(media: CatalogMedia): String {
    val season = media.season?.let { name -> CatalogSeason.entries.firstOrNull { it.name == name } }
    val year = media.seasonYear
    val aired = if (season != null && year != null) seasonLabel(season, year) else media.startYear?.toString()
    return listOfNotNull(
        media.format?.let(::formatLabel),
        aired,
        media.episodes?.let { stringResource(MR.strings.discover_episodes_count, it) },
        media.averageScore?.let { "★ $it%" },
    ).joinToString(" · ")
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Details(media: CatalogMedia) {
    val nextAt = media.nextAiringAtMs
    if (media.nextEpisode != null && nextAt != null) {
        Spacer(Modifier.height(18.dp))
        Text(
            stringResource(
                MR.strings.media_upcoming_in,
                media.nextEpisode,
                AniListAiring.countdown(nextAt - System.currentTimeMillis()),
            ),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
        )
    }
    if (media.genres.isNotEmpty()) {
        Spacer(Modifier.height(16.dp))
        FlowRow(verticalArrangement = Arrangement.spacedBy(6.dp)) { MediaChips(media.genres) }
    }
    media.description?.let { description ->
        var expanded by rememberSaveable { mutableStateOf(false) }
        Spacer(Modifier.height(14.dp))
        Text(
            description,
            style = MaterialTheme.typography.bodyMedium,
            maxLines = if (expanded) Int.MAX_VALUE else 5,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.clickable { expanded = !expanded },
        )
    }
}

/** "Matched on TestMedia · Change". */
@Composable
fun MatchedOnLine(sourceName: String, onChange: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 8.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(MR.strings.discover_matched_on, sourceName),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            " · ",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            stringResource(MR.strings.discover_change),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier
                .clip(CircleShape)
                .clickable(onClick = onChange)
                .padding(horizontal = 4.dp, vertical = 6.dp),
        )
    }
}

private val HEADER_HEIGHT = 260.dp
