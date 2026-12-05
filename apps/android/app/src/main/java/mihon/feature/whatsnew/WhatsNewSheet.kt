package mihon.feature.whatsnew

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.icerock.moko.resources.StringResource
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.tachiyomi.BuildConfig
import eu.kanade.tachiyomi.util.system.friendsConfigured
import mihon.app.di.appGraph
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Autorenew
import mihon.icons.materialsymbols.rounded.Bedtime
import mihon.icons.materialsymbols.rounded.Book
import mihon.icons.materialsymbols.rounded.BugReport
import mihon.icons.materialsymbols.rounded.CalendarMonth
import mihon.icons.materialsymbols.rounded.Code
import mihon.icons.materialsymbols.rounded.Dns
import mihon.icons.materialsymbols.rounded.Download
import mihon.icons.materialsymbols.rounded.Explore
import mihon.icons.materialsymbols.rounded.Favorite
import mihon.icons.materialsymbols.rounded.Group
import mihon.icons.materialsymbols.rounded.Hub
import mihon.icons.materialsymbols.rounded.Info
import mihon.icons.materialsymbols.rounded.LocalFireDepartment
import mihon.icons.materialsymbols.rounded.LocalLibrary
import mihon.icons.materialsymbols.rounded.Mobile
import mihon.icons.materialsymbols.rounded.Movie
import mihon.icons.materialsymbols.rounded.Person
import mihon.icons.materialsymbols.rounded.Photo
import mihon.icons.materialsymbols.rounded.Public
import mihon.icons.materialsymbols.rounded.RocketLaunch
import mihon.icons.materialsymbols.rounded.Schedule
import mihon.icons.materialsymbols.rounded.Search
import mihon.icons.materialsymbols.rounded.Security
import mihon.icons.materialsymbols.rounded.Share
import mihon.icons.materialsymbols.rounded.SmartDisplay
import mihon.icons.materialsymbols.rounded.Speed
import mihon.icons.materialsymbols.rounded.Storage
import mihon.icons.materialsymbols.rounded.Subtitles
import mihon.icons.materialsymbols.rounded.SwapHoriz
import mihon.icons.materialsymbols.rounded.Sync
import mihon.icons.materialsymbols.rounded.TravelExplore
import mihon.icons.materialsymbols.rounded.Verified
import mihon.icons.materialsymbols.rounded.VideoLibrary
import tachiyomi.core.common.preference.Preference
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.util.collectAsState

internal class Highlight(val icon: ImageVector, val color: Color, val title: StringResource, val detail: StringResource)

/**
 * Highlights per versionCode, newest last. Every release adds an entry for its versionCode (WhatsNewNotesTest fails
 * otherwise), so each update says what changed.
 */
internal val notesByVersion: List<Pair<Int, List<Highlight>>> = listOf(
    41 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Favorite,
            Color(0xFFFF2D55),
            MR.strings.whats_new_41_series_title,
            MR.strings.whats_new_41_series,
        ),
        Highlight(
            MaterialSymbols.Rounded.Book,
            Color(0xFF007AFF),
            MR.strings.whats_new_41_reader_title,
            MR.strings.whats_new_41_reader,
        ),
        Highlight(
            MaterialSymbols.Rounded.Photo,
            Color(0xFFAF52DE),
            MR.strings.whats_new_41_screenshots_title,
            MR.strings.whats_new_41_screenshots,
        ),
        Highlight(
            MaterialSymbols.Rounded.CalendarMonth,
            Color(0xFFFF9500),
            MR.strings.whats_new_41_recaps_title,
            MR.strings.whats_new_41_recaps,
        ),
        Highlight(
            MaterialSymbols.Rounded.LocalLibrary,
            Color(0xFF34C759),
            MR.strings.whats_new_41_library_title,
            MR.strings.whats_new_41_library,
        ),
        Highlight(
            MaterialSymbols.Rounded.Person,
            Color(0xFF5856D6),
            MR.strings.whats_new_41_onboarding_title,
            MR.strings.whats_new_41_onboarding,
        ),
    ),
    42 to listOf(
        Highlight(
            MaterialSymbols.Rounded.CalendarMonth,
            Color(0xFFFF9500),
            MR.strings.whats_new_42_recaps_title,
            MR.strings.whats_new_42_recaps,
        ),
        Highlight(
            MaterialSymbols.Rounded.Book,
            Color(0xFF007AFF),
            MR.strings.whats_new_42_menus_title,
            MR.strings.whats_new_42_menus,
        ),
    ),
    44 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Photo,
            Color(0xFFAF52DE),
            MR.strings.whats_new_44_cards_title,
            MR.strings.whats_new_44_cards,
        ),
        Highlight(
            MaterialSymbols.Rounded.Info,
            Color(0xFF8E8E93),
            MR.strings.whats_new_44_version_title,
            MR.strings.whats_new_44_version,
        ),
    ),
    45 to listOf(
        Highlight(
            MaterialSymbols.Rounded.RocketLaunch,
            Color(0xFFFF9500),
            MR.strings.whats_new_45_faster_title,
            MR.strings.whats_new_45_faster,
        ),
        Highlight(
            MaterialSymbols.Rounded.Mobile,
            Color(0xFF8E8E93),
            MR.strings.whats_new_45_plain_title,
            MR.strings.whats_new_45_plain,
        ),
        Highlight(
            MaterialSymbols.Rounded.Schedule,
            Color(0xFF007AFF),
            MR.strings.whats_new_45_paged_title,
            MR.strings.whats_new_45_paged,
        ),
        Highlight(
            MaterialSymbols.Rounded.Share,
            Color(0xFFAF52DE),
            MR.strings.whats_new_45_cards_title,
            MR.strings.whats_new_45_cards,
        ),
    ),
    46 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Code,
            Color(0xFF34C759),
            MR.strings.whats_new_46_js_title,
            MR.strings.whats_new_46_js,
        ),
    ),
    47 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Public,
            Color(0xFF5856D6),
            MR.strings.whats_new_47_english_title,
            MR.strings.whats_new_47_english,
        ),
        Highlight(
            MaterialSymbols.Rounded.Explore,
            Color(0xFFAF52DE),
            MR.strings.whats_new_47_more_like_this_title,
            MR.strings.whats_new_47_more_like_this,
        ),
    ),
    48 to listOf(
        Highlight(
            MaterialSymbols.Rounded.LocalFireDepartment,
            Color(0xFFFF9500),
            MR.strings.whats_new_48_grading_title,
            MR.strings.whats_new_48_grading,
        ),
    ),
    49 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Photo,
            Color(0xFFAF52DE),
            MR.strings.whats_new_49_card_fronts_title,
            MR.strings.whats_new_49_card_fronts,
        ),
        Highlight(
            MaterialSymbols.Rounded.Explore,
            Color(0xFF34C759),
            MR.strings.whats_new_49_zoom_out_title,
            MR.strings.whats_new_49_zoom_out,
        ),
    ),
    MEDIA_SHOWCASE_VERSION to listOf(
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFFFF2D55),
            MR.strings.whats_new_50_media_title,
            MR.strings.whats_new_50_media,
        ),
        Highlight(
            MaterialSymbols.Rounded.Movie,
            Color(0xFFAF52DE),
            MR.strings.whats_new_50_modes_title,
            MR.strings.whats_new_50_modes,
        ),
    ),
    51 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Favorite,
            Color(0xFF34C759),
            MR.strings.whats_new_51_tracking_title,
            MR.strings.whats_new_51_tracking,
        ),
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFFFF2D55),
            MR.strings.whats_new_51_player_title,
            MR.strings.whats_new_51_player,
        ),
        Highlight(
            MaterialSymbols.Rounded.Schedule,
            Color(0xFF5856D6),
            MR.strings.whats_new_51_updates_title,
            MR.strings.whats_new_51_updates,
        ),
    ),
    BRAND_SHOWCASE_VERSION to listOf(
        Highlight(
            MaterialSymbols.Rounded.Bedtime,
            Color(0xFFFFC27A),
            MR.strings.whats_new_52_brand_title,
            MR.strings.whats_new_52_brand,
        ),
        Highlight(
            MaterialSymbols.Rounded.Verified,
            Color(0xFF34C759),
            MR.strings.whats_new_52_same_title,
            MR.strings.whats_new_52_same_detail,
        ),
    ),
    53 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Explore,
            Color(0xFF5856D6),
            MR.strings.whats_new_53_discover_title,
            MR.strings.whats_new_53_discover,
        ),
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFFFF2D55),
            MR.strings.whats_new_53_show_title,
            MR.strings.whats_new_53_show,
        ),
        Highlight(
            MaterialSymbols.Rounded.CalendarMonth,
            Color(0xFF34C759),
            MR.strings.whats_new_53_schedule_title,
            MR.strings.whats_new_53_schedule,
        ),
    ),
    54 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Movie,
            Color(0xFFFF9500),
            MR.strings.whats_new_54_tv_title,
            MR.strings.whats_new_54_tv,
        ),
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFF5856D6),
            MR.strings.whats_new_54_addons_title,
            MR.strings.whats_new_54_addons,
        ),
        Highlight(
            MaterialSymbols.Rounded.Subtitles,
            Color(0xFF34C759),
            MR.strings.whats_new_54_subs_title,
            MR.strings.whats_new_54_subs,
        ),
    ),
    55 to listOf(
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFFFF2D55),
            MR.strings.whats_new_55_pages_title,
            MR.strings.whats_new_55_pages,
        ),
        Highlight(
            MaterialSymbols.Rounded.Movie,
            Color(0xFFFFB340),
            MR.strings.whats_new_55_movies_title,
            MR.strings.whats_new_55_movies,
        ),
        Highlight(
            MaterialSymbols.Rounded.Verified,
            Color(0xFF34C759),
            MR.strings.whats_new_55_trackers_title,
            MR.strings.whats_new_55_trackers,
        ),
    ),
    56 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Movie,
            Color(0xFFFFB340),
            MR.strings.whats_new_56_header_title,
            MR.strings.whats_new_56_header,
        ),
        Highlight(
            MaterialSymbols.Rounded.Verified,
            Color(0xFF34C759),
            MR.strings.whats_new_56_tracking_title,
            MR.strings.whats_new_56_tracking,
        ),
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFFFF2D55),
            MR.strings.whats_new_56_player_title,
            MR.strings.whats_new_56_player,
        ),
    ),
    57 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Download,
            Color(0xFF007AFF),
            MR.strings.whats_new_57_downloads_title,
            MR.strings.whats_new_57_downloads,
        ),
        Highlight(
            MaterialSymbols.Rounded.Autorenew,
            Color(0xFFFF9500),
            MR.strings.whats_new_57_failover_title,
            MR.strings.whats_new_57_failover,
        ),
        Highlight(
            MaterialSymbols.Rounded.Storage,
            Color(0xFF34C759),
            MR.strings.whats_new_57_storage_title,
            MR.strings.whats_new_57_storage,
        ),
    ),
    58 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Subtitles,
            Color(0xFFFF2D55),
            MR.strings.whats_new_58_subdub_title,
            MR.strings.whats_new_58_subdub,
        ),
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFF34C759),
            MR.strings.whats_new_58_play_title,
            MR.strings.whats_new_58_play,
        ),
    ),
    63 to listOf(
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFF5856D6),
            MR.strings.whats_new_63_tv_title,
            MR.strings.whats_new_63_tv,
        ),
        Highlight(
            MaterialSymbols.Rounded.Share,
            Color(0xFF007AFF),
            MR.strings.whats_new_63_send_title,
            MR.strings.whats_new_63_send,
        ),
        Highlight(
            MaterialSymbols.Rounded.Search,
            Color(0xFF34C759),
            MR.strings.whats_new_63_anilist_title,
            MR.strings.whats_new_63_anilist,
        ),
        Highlight(
            MaterialSymbols.Rounded.SwapHoriz,
            Color(0xFFFF9500),
            MR.strings.whats_new_63_watching_title,
            MR.strings.whats_new_63_watching,
        ),
    ),
    ACCOUNTS_SHOWCASE_VERSION to listOf(
        Highlight(
            MaterialSymbols.Rounded.Sync,
            Color(0xFF007AFF),
            MR.strings.whats_new_65_accounts_title,
            MR.strings.whats_new_65_accounts,
        ),
        Highlight(
            MaterialSymbols.Rounded.Group,
            Color(0xFFFF2D55),
            MR.strings.whats_new_65_friends_title,
            MR.strings.whats_new_65_friends,
        ),
    ),
    66 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Verified,
            Color(0xFF5856D6),
            MR.strings.whats_new_66_app_title,
            MR.strings.whats_new_66_app,
        ),
        Highlight(
            MaterialSymbols.Rounded.LocalLibrary,
            Color(0xFF34C759),
            MR.strings.whats_new_66_library_title,
            if (friendsConfigured) MR.strings.whats_new_66_library_friends else MR.strings.whats_new_66_library,
        ),
        Highlight(
            MaterialSymbols.Rounded.Storage,
            Color(0xFFFF9500),
            MR.strings.whats_new_66_sources_title,
            MR.strings.whats_new_66_sources,
        ),
        Highlight(
            MaterialSymbols.Rounded.Group,
            Color(0xFFAF52DE),
            MR.strings.whats_new_66_community_title,
            MR.strings.whats_new_66_community,
        ),
    ),
    67 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Verified,
            Color(0xFF34C759),
            MR.strings.whats_new_67_fix_title,
            MR.strings.whats_new_67_fix,
        ),
    ),
    68 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Search,
            Color(0xFF007AFF),
            MR.strings.whats_new_68_find_title,
            MR.strings.whats_new_68_find,
        ),
        Highlight(
            MaterialSymbols.Rounded.Person,
            Color(0xFFFF9500),
            MR.strings.whats_new_68_beta_title,
            MR.strings.whats_new_68_beta,
        ),
        Highlight(
            MaterialSymbols.Rounded.Verified,
            Color(0xFF34C759),
            MR.strings.whats_new_68_privacy_title,
            MR.strings.whats_new_68_privacy,
        ),
    ),
    69 to listOf(
        Highlight(
            MaterialSymbols.Rounded.Download,
            Color(0xFFAF52DE),
            MR.strings.whats_new_69_torrent_title,
            MR.strings.whats_new_69_torrent,
        ),
        Highlight(
            MaterialSymbols.Rounded.Security,
            Color(0xFF34C759),
            MR.strings.whats_new_69_vpn_title,
            MR.strings.whats_new_69_vpn,
        ),
        Highlight(
            MaterialSymbols.Rounded.RocketLaunch,
            Color(0xFF30B0C7),
            MR.strings.whats_new_69_torbox_title,
            MR.strings.whats_new_69_torbox,
        ),
        Highlight(
            MaterialSymbols.Rounded.Storage,
            Color(0xFF5856D6),
            MR.strings.whats_new_69_servers_title,
            MR.strings.whats_new_69_servers,
        ),
        Highlight(
            MaterialSymbols.Rounded.Dns,
            Color(0xFF34C759),
            MR.strings.whats_new_69_suwayomi_title,
            MR.strings.whats_new_69_suwayomi,
        ),
        Highlight(
            MaterialSymbols.Rounded.Dns,
            Color(0xFF5856D6),
            MR.strings.whats_new_69_library_servers_title,
            MR.strings.whats_new_69_library_servers,
        ),
        Highlight(
            MaterialSymbols.Rounded.Code,
            Color(0xFFFF9500),
            MR.strings.whats_new_69_plugins_title,
            MR.strings.whats_new_69_plugins,
        ),
        Highlight(
            MaterialSymbols.Rounded.Hub,
            Color(0xFF007AFF),
            MR.strings.whats_new_69_hub_title,
            MR.strings.whats_new_69_hub,
        ),
        Highlight(
            MaterialSymbols.Rounded.Speed,
            Color(0xFF34C759),
            MR.strings.whats_new_69_live_title,
            MR.strings.whats_new_69_live,
        ),
        Highlight(
            MaterialSymbols.Rounded.Subtitles,
            Color(0xFF007AFF),
            MR.strings.whats_new_69_search_subtitles_title,
            MR.strings.whats_new_69_search_subtitles,
        ),
        Highlight(
            MaterialSymbols.Rounded.TravelExplore,
            Color(0xFF5856D6),
            MR.strings.whats_new_69_search_popular_title,
            MR.strings.whats_new_69_search_popular,
        ),
        Highlight(
            MaterialSymbols.Rounded.VideoLibrary,
            Color(0xFFFF2D55),
            MR.strings.whats_new_69_seasons_title,
            MR.strings.whats_new_69_seasons,
        ),
        Highlight(
            MaterialSymbols.Rounded.BugReport,
            Color(0xFFFF9500),
            MR.strings.whats_new_69_fixes_title,
            MR.strings.whats_new_69_fixes,
        ),
    ),
    70 to listOf(
        Highlight(
            MaterialSymbols.Rounded.SmartDisplay,
            Color(0xFFAF52DE),
            MR.strings.whats_new_70_aniyomi_title,
            MR.strings.whats_new_70_aniyomi,
        ),
        Highlight(
            MaterialSymbols.Rounded.LocalLibrary,
            Color(0xFF007AFF),
            MR.strings.whats_new_70_layouts_title,
            MR.strings.whats_new_70_layouts,
        ),
        Highlight(
            MaterialSymbols.Rounded.VideoLibrary,
            Color(0xFF5856D6),
            MR.strings.whats_new_70_show_in_library_title,
            MR.strings.whats_new_70_show_in_library,
        ),
        Highlight(
            MaterialSymbols.Rounded.Info,
            Color(0xFFFF9500),
            MR.strings.whats_new_70_repo_links_title,
            MR.strings.whats_new_70_repo_links,
        ),
        Highlight(
            MaterialSymbols.Rounded.LocalLibrary,
            Color(0xFF34C759),
            MR.strings.whats_new_70_tracker_import_title,
            MR.strings.whats_new_70_tracker_import,
        ),
    ),
)

/** The notes to show: every release after [sinceVersion] (so a skipped update isn't missed), else the latest. */
fun whatsNewVersions(sinceVersion: Int, all: List<Int> = notesByVersion.map { it.first }): List<Int> =
    all.filter { it > sinceVersion }.ifEmpty { all.takeLast(1) }.sortedDescending()

/** Whether to show the sheet after an update; a fresh install, which gets onboarding instead, never does. */
fun shouldShowWhatsNew(seenVersion: Int, currentVersion: Int, onboarded: Boolean): Boolean =
    onboarded && seenVersion < currentVersion && notesByVersion.any { it.first > seenVersion }

/** The release's highlights and switches for the settings it introduced, shown once after each update. */
@Composable
fun WhatsNewSheet(sinceVersion: Int = 0, onSetUpAccount: () -> Unit = {}, onDismissRequest: () -> Unit) {
    val versions = whatsNewVersions(sinceVersion)
    // Releases with a showcase open with it, newest first; older notes, if any, follow.
    val showcases = listOf(ACCOUNTS_SHOWCASE_VERSION, BRAND_SHOWCASE_VERSION, MEDIA_SHOWCASE_VERSION)
        .filter { it in versions }
    val listed = versions - showcases.toSet()
    var step by rememberSaveable { mutableIntStateOf(0) }
    if (step < showcases.size) {
        val more = step < showcases.lastIndex || listed.isNotEmpty()
        val onFinish: () -> Unit = { if (more) step++ else onDismissRequest() }
        val finishLabel = if (more) MR.strings.media_showcase_next else MR.strings.whats_new_done
        AdaptiveSheet(onDismissRequest = onDismissRequest) {
            key(step) {
                when (showcases[step]) {
                    ACCOUNTS_SHOWCASE_VERSION -> AccountsShowcase(
                        onFinish = onFinish,
                        finishLabel = finishLabel,
                        onSetUp = {
                            onDismissRequest()
                            onSetUpAccount()
                        },
                    )
                    BRAND_SHOWCASE_VERSION -> BrandShowcase(onFinish, finishLabel)
                    else -> MediaShowcase(onFinish, finishLabel)
                }
            }
        }
        return
    }
    if (listed.isEmpty()) return
    WhatsNewList(listed, onDismissRequest)
}

@Composable
private fun WhatsNewList(versions: List<Int>, onDismissRequest: () -> Unit) {
    val graph = LocalContext.current.appGraph
    val library = graph.libraryPreferences
    val habits = graph.habitsPreferences

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            modifier = Modifier
                .verticalScroll(rememberScrollState())
                .padding(vertical = 20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(
                text = stringResource(MR.strings.whats_new_in_version, BuildConfig.VERSION_NAME),
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp),
            )
            versions.forEach { version ->
                val highlights = notesByVersion.first { it.first == version }.second
                GroupedSection(header = if (versions.size > 1) "Version $version" else null) {
                    highlights.forEachIndexed { index, item ->
                        if (index > 0) GroupedDivider()
                        GroupedRow(
                            title = stringResource(item.title),
                            subtitle = stringResource(item.detail),
                            icon = item.icon,
                            iconColor = item.color,
                            chevron = false,
                        )
                    }
                }
            }
            // Switches only for the releases that brought them, not on every later update.
            val switches = whatsNewSwitches(versions)
            if (switches.isNotEmpty()) {
                GroupedSection(
                    header = stringResource(MR.strings.whats_new_switches),
                    footer = stringResource(MR.strings.whats_new_switches_footer),
                ) {
                    switches.forEachIndexed { index, switch ->
                        if (index > 0) GroupedDivider()
                        when (switch) {
                            WhatsNewSwitch.PersonalBox -> PreferenceSwitch(
                                library.detailsPersonalBox,
                                MR.strings.pref_details_personal_box,
                                MaterialSymbols.Rounded.Favorite,
                                Color(0xFFFF2D55),
                            )
                            WhatsNewSwitch.MoreLikeThis -> PreferenceSwitch(
                                library.detailsMoreLikeThis,
                                MR.strings.pref_details_more_like_this,
                                MaterialSymbols.Rounded.Explore,
                                Color(0xFFAF52DE),
                            )
                            WhatsNewSwitch.DailyGoal -> PreferenceSwitch(
                                habits.dailyGoalEnabled,
                                MR.strings.habits_pref_goal,
                                MaterialSymbols.Rounded.LocalFireDepartment,
                                Color(0xFFFF9500),
                            )
                            WhatsNewSwitch.ChapterToast -> PreferenceSwitch(
                                habits.chapterToast,
                                MR.strings.habits_pref_toast,
                                MaterialSymbols.Rounded.Info,
                                Color(0xFF007AFF),
                            )
                            WhatsNewSwitch.EnglishTitles -> PreferenceSwitch(
                                library.englishTitles,
                                MR.strings.pref_english_titles,
                                MaterialSymbols.Rounded.Public,
                                Color(0xFF5856D6),
                            )
                            WhatsNewSwitch.Media -> PreferenceSwitch(
                                graph.mediaPreferences.enabled,
                                MR.strings.pref_media_enabled,
                                MaterialSymbols.Rounded.SmartDisplay,
                                Color(0xFFFF2D55),
                            )
                        }
                    }
                }
            }
            Button(
                onClick = onDismissRequest,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp),
            ) {
                Text(stringResource(MR.strings.whats_new_done))
            }
        }
    }
}

@Composable
private fun PreferenceSwitch(preference: Preference<Boolean>, title: StringResource, icon: ImageVector, color: Color) {
    val checked by preference.collectAsState()
    GroupedSwitchRow(
        title = stringResource(title),
        checked = checked,
        onCheckedChange = preference::set,
        icon = icon,
        iconColor = color,
    )
}
