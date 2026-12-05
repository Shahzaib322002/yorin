package mihon.feature.media.aniyomi

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import eu.kanade.tachiyomi.extension.model.InstallStep
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import java.util.Locale

class AniyomiExtensionActions(
    val install: (AniyomiExtension.Available) -> Unit,
    val updateAll: (List<AniyomiExtension.Available>) -> Unit,
    val uninstall: (String) -> Unit,
    val trust: (AniyomiExtension.Untrusted) -> Unit,
    val open: (AniyomiExtension.Installed) -> Unit,
)

/** The "Anime extensions" rows of Extensions & Add-ons. */
fun LazyListScope.aniyomiExtensionItems(
    sections: AniyomiExtensionSections,
    steps: Map<String, InstallStep>,
    actions: AniyomiExtensionActions,
) {
    if (sections.isEmpty) return
    item(key = "anime-header") {
        GroupedSectionHeader(title = stringResource(MR.strings.media_anime_extensions))
    }
    if (sections.broken.isNotEmpty()) {
        item(key = "anime-broken") {
            GroupedSection(header = stringResource(MR.strings.media_broken_sources)) {
                sections.broken.forEachIndexed { index, broken ->
                    if (index > 0) GroupedDivider()
                    GroupedRow(
                        title = broken.name,
                        subtitle = broken.reason,
                        titleColor = IosColors.Red,
                        chevron = false,
                        trailing = {
                            TextButton(onClick = { actions.uninstall(broken.pkgName) }) {
                                Text(stringResource(MR.strings.ext_uninstall))
                            }
                        },
                    )
                }
            }
        }
    }
    if (sections.untrusted.isNotEmpty()) {
        item(key = "anime-untrusted") {
            GroupedSection(header = stringResource(MR.strings.ext_untrusted)) {
                sections.untrusted.forEachIndexed { index, extension ->
                    if (index > 0) GroupedDivider()
                    UntrustedRow(extension, actions)
                }
            }
        }
    }
    if (sections.updates.isNotEmpty()) {
        item(key = "anime-updates") {
            Column {
                GroupedSectionHeader(
                    title = stringResource(MR.strings.ext_updates_pending),
                    trailing = {
                        TextButton(onClick = { actions.updateAll(sections.updates) }) {
                            Text(stringResource(MR.strings.media_update_all))
                        }
                    },
                )
                GroupedSection {
                    sections.updates.forEachIndexed { index, extension ->
                        if (index > 0) GroupedDivider()
                        AvailableRow(extension, steps[extension.pkgName], stringResource(MR.strings.ext_update)) {
                            actions.install(extension)
                        }
                    }
                }
            }
        }
    }
    if (sections.installed.isNotEmpty()) {
        item(key = "anime-installed") {
            GroupedSection(header = stringResource(MR.strings.ext_installed)) {
                sections.installed.forEachIndexed { index, extension ->
                    if (index > 0) GroupedDivider()
                    GroupedRow(
                        title = extension.name,
                        subtitle = subtitle(extension.versionName, extension.lang),
                        chevron = extension.sources.any {
                            it is eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
                        },
                        trailing = {
                            TextButton(onClick = { actions.uninstall(extension.pkgName) }) {
                                Text(stringResource(MR.strings.ext_uninstall))
                            }
                        },
                        onClick = { actions.open(extension) },
                    )
                }
            }
        }
    }
    sections.available.forEach { (lang, extensions) ->
        item(key = "anime-lang-$lang") {
            GroupedSection(header = "${stringResource(MR.strings.media_anime_extensions)} · ${languageName(lang)}") {
                extensions.forEachIndexed { index, extension ->
                    if (index > 0) GroupedDivider()
                    AvailableRow(extension, steps[extension.pkgName], stringResource(MR.strings.action_install)) {
                        actions.install(extension)
                    }
                }
            }
        }
    }
}

@Composable
private fun AvailableRow(
    extension: AniyomiExtension.Available,
    step: InstallStep?,
    action: String,
    onClick: () -> Unit,
) {
    GroupedRow(
        title = extension.name,
        subtitle = listOfNotNull(subtitle(extension.versionName, extension.lang), extension.storeName)
            .joinToString(" · "),
        chevron = false,
        trailing = {
            if (step != null && !step.isCompleted()) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            } else {
                TextButton(onClick = onClick) { Text(action) }
            }
        },
    )
}

@Composable
private fun UntrustedRow(extension: AniyomiExtension.Untrusted, actions: AniyomiExtensionActions) {
    var confirm by remember { mutableStateOf(false) }
    GroupedRow(
        title = extension.name,
        subtitle = extension.versionName,
        chevron = false,
        trailing = {
            TextButton(onClick = { confirm = true }) { Text(stringResource(MR.strings.ext_trust)) }
        },
    )
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(stringResource(MR.strings.untrusted_extension)) },
            text = { Text(stringResource(MR.strings.untrusted_extension_message)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirm = false
                        actions.trust(extension)
                    },
                ) { Text(stringResource(MR.strings.ext_trust)) }
            },
            dismissButton = {
                TextButton(
                    onClick = {
                        confirm = false
                        actions.uninstall(extension.pkgName)
                    },
                ) { Text(stringResource(MR.strings.ext_uninstall)) }
            },
        )
    }
}

private fun subtitle(version: String, lang: String): String =
    listOfNotNull(version, lang.uppercase().ifBlank { null }).joinToString(" · ")

@Composable
private fun languageName(code: String): String = when (code) {
    "all" -> stringResource(MR.strings.all)
    else -> Locale.forLanguageTag(code).getDisplayName(Locale.getDefault()).ifBlank { code }
        .replaceFirstChar { it.titlecase(Locale.getDefault()) }
}
