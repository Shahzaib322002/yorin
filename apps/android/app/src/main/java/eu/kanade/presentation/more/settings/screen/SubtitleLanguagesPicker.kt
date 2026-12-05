package eu.kanade.presentation.more.settings.screen

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.more.settings.widget.TextPreferenceWidget
import eu.kanade.tachiyomi.ui.player.PlayerPreferences
import mihon.feature.media.core.MediaLanguage
import tachiyomi.core.common.preference.Preference
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.LabeledCheckbox
import tachiyomi.presentation.core.i18n.stringResource

/** The "Subtitle languages" list: the chosen ones first, then every other language by name, narrowed by a search. */
object SubtitleLanguagePicker {
    fun rows(chosen: List<String>, offered: List<String>, query: String, name: (String) -> String): List<String> {
        val q = query.trim().lowercase()
        val others = (offered - chosen.toSet()).sortedBy { name(it).lowercase() }
        return (chosen + others).filter { q.isEmpty() || it.lowercase().startsWith(q) || q in name(it).lowercase() }
    }

    /** At least one language stays chosen. */
    fun toggle(chosen: List<String>, code: String): List<String> = when {
        code !in chosen -> chosen + code
        chosen.size > 1 -> chosen - code
        else -> chosen
    }
}

/** Settings › Watching › Subtitle languages: the chosen languages and a dialog to pick them, with a search. */
@Composable
fun SubtitleLanguagesPreference(preference: Preference<Set<String>>) {
    val stored by preference.changes().collectAsState(preference.get())
    var open by rememberSaveable { mutableStateOf(false) }
    val chosen = PlayerPreferences.orderedLanguages(stored)
    TextPreferenceWidget(
        title = stringResource(MR.strings.player_preferred_subtitles),
        subtitle = chosen.joinToString { MediaLanguage.displayName(it) },
        onPreferenceClick = { open = true },
    )
    if (!open) return
    var picked by remember { mutableStateOf(chosen) }
    var query by remember { mutableStateOf("") }
    val offered = remember {
        PlayerPreferences.SUBTITLE_LANGUAGES +
            chosen.filterNot { it in PlayerPreferences.SUBTITLE_LANGUAGES }
    }
    val rows = SubtitleLanguagePicker.rows(picked, offered, query, MediaLanguage::displayName)
    AlertDialog(
        onDismissRequest = { open = false },
        title = { Text(stringResource(MR.strings.player_preferred_subtitles)) },
        text = {
            Column {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text(stringResource(MR.strings.action_search)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                LazyColumn(modifier = Modifier.weight(1f, fill = false).padding(top = 8.dp)) {
                    items(rows, key = { it }) { code ->
                        val flag = MediaLanguage.flag(code)?.let { "$it  " }.orEmpty()
                        LabeledCheckbox(
                            label = flag + MediaLanguage.displayName(code),
                            checked = code in picked,
                            onCheckedChange = { picked = SubtitleLanguagePicker.toggle(picked, code) },
                        )
                    }
                }
                Text(
                    stringResource(MR.strings.player_preferred_subtitles_footer),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 8.dp),
                )
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    preference.set(picked.toSet())
                    open = false
                },
            ) { Text(stringResource(MR.strings.action_ok)) }
        },
        dismissButton = {
            TextButton(onClick = { open = false }) { Text(stringResource(MR.strings.action_cancel)) }
        },
    )
}
