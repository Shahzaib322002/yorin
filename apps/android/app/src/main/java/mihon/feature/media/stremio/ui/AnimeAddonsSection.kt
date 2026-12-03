package mihon.feature.media.stremio.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import mihon.app.di.appGraph
import mihon.feature.media.stremio.AnimeStremio
import mihon.feature.media.stremio.InstalledAddon
import mihon.feature.media.stremio.StremioPreferences
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.util.collectAsState

/**
 * Anime › Sources › Add-ons: the installed Stremio add-ons that take anime ids, each with "Use for anime"
 * (`docs/stremio-anime.md`). Left out when none does.
 */
@Composable
fun AnimeAddonsSection() {
    val graph = LocalContext.current.appGraph
    val manager = graph.stremioAddonManager
    val preferences = graph.stremioPreferences
    val addons by manager.addons.collectAsState()
    LaunchedEffect(Unit) { manager.start() }
    val shown = addons.orEmpty().filter { AnimeStremio.support(it.manifest) != AnimeStremio.Support.NONE }
    if (shown.isEmpty()) return
    val kitsu = stringResource(MR.strings.stremio_anime_kitsu)
    val imdb = stringResource(MR.strings.stremio_anime_imdb)
    val off = stringResource(MR.strings.stremio_off)
    GroupedSection(
        header = stringResource(MR.strings.media_segment_addons),
        footer = stringResource(MR.strings.stremio_anime_footer),
    ) {
        shown.forEachIndexed { index, addon ->
            if (index > 0) GroupedDivider()
            val support = if (AnimeStremio.support(addon.manifest) == AnimeStremio.Support.KITSU) kitsu else imdb
            AnimeAddonRow(addon, preferences, support, off)
        }
    }
}

@Composable
private fun AnimeAddonRow(addon: InstalledAddon, preferences: StremioPreferences, support: String, off: String) {
    val switch = remember(addon.manifest.id) { preferences.animeSwitch(addon.manifest.id) }
    // Read so the row follows the switch; the default (unset) comes from the manifest.
    switch.collectAsState().value
    val usable = addon.enabled && !addon.needsSetup
    val host = addon.url.takeUnless { addon.needsSetup }?.let { runCatching { java.net.URI(it).host }.getOrNull() }
    GroupedSwitchRow(
        title = addon.name,
        subtitle = listOfNotNull(support, host, off.takeUnless { addon.enabled }).joinToString(" · "),
        checked = usable && preferences.usesForAnime(addon.manifest),
        onCheckedChange = { on -> if (usable) switch.set(on) },
    )
}
