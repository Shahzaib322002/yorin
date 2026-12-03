package mihon.feature.media.ui.extensions

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import mihon.app.di.appGraph
import mihon.feature.media.runtime.MediaSettingDef
import mihon.feature.media.ui.UnverifiedBadge
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Delete
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.GroupedDivider
import tachiyomi.presentation.core.components.GroupedRow
import tachiyomi.presentation.core.components.GroupedSwitchRow
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.GroupedSection
import tachiyomi.presentation.core.theme.IosColors

/** A source's details, its `getSettings` schema as rows, and Uninstall. */
class MediaSourceSettingsScreen(private val sourceId: Long) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val scope = rememberCoroutineScope()
        val manager = LocalContext.current.appGraph.mediaSourceManager
        val installed by manager.installed.collectAsState()
        val source = installed?.get(sourceId)
        var defs by remember { mutableStateOf(source?.host?.description?.settings.orEmpty()) }
        var values by remember { mutableStateOf(source?.host?.settingValues().orEmpty()) }
        var editing by remember { mutableStateOf<MediaSettingDef?>(null) }

        LaunchedEffect(source?.host) {
            val host = source?.host ?: return@LaunchedEffect
            runCatching { host.getSettings() }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { defs = it }
            values = host.settingValues()
        }
        val set: (String, JsonElement?) -> Unit = { key, value ->
            scope.launch {
                source?.host?.setSetting(key, value)
                values = source?.host?.settingValues().orEmpty()
            }
        }

        Scaffold(topBar = { AppBar(title = source?.entry?.name ?: "", navigateUp = navigator::pop) }) { padding ->
            if (source == null) return@Scaffold
            LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(bottom = 24.dp)) {
                item {
                    GroupedSection {
                        GroupedRow(
                            title = stringResource(MR.strings.media_source_version),
                            value = source.entry.version,
                            chevron = false,
                        )
                        GroupedDivider()
                        GroupedRow(
                            title = stringResource(MR.strings.media_source_repository),
                            subtitle = source.entry.repoUrl,
                            chevron = false,
                            trailing = if (!source.verified) {
                                { UnverifiedBadge(stringResource(MR.strings.media_unverified)) }
                            } else {
                                null
                            },
                        )
                    }
                }
                if (defs.isNotEmpty()) {
                    item {
                        GroupedSection(header = stringResource(MR.strings.action_settings)) {
                            defs.forEachIndexed { index, def ->
                                if (index > 0) GroupedDivider()
                                SettingRow(def, values[def.key] ?: def.default, onToggle = {
                                    set(def.key, JsonPrimitive(it))
                                }) {
                                    editing = def
                                }
                            }
                        }
                    }
                }
                item {
                    GroupedSection {
                        GroupedRow(
                            title = stringResource(MR.strings.ext_uninstall),
                            icon = MaterialSymbols.Rounded.Delete,
                            iconColor = IosColors.Red,
                            titleColor = IosColors.Red,
                            chevron = false,
                            onClick = {
                                scope.launch {
                                    manager.uninstall(sourceId)
                                    navigator.pop()
                                }
                            },
                        )
                    }
                }
            }
        }

        editing?.let { def ->
            SettingDialog(
                def = def,
                current = values[def.key] ?: def.default,
                onDismissRequest = { editing = null },
                onConfirm = {
                    set(def.key, it)
                    editing = null
                },
            )
        }
    }
}

private fun JsonElement?.text(): String = (this as? JsonPrimitive)?.contentOrNull.orEmpty()

@Composable
private fun SettingRow(def: MediaSettingDef, value: JsonElement, onToggle: (Boolean) -> Unit, onEdit: () -> Unit) {
    when (def.type) {
        "bool" -> GroupedSwitchRow(
            title = def.label,
            checked = (value as? JsonPrimitive)?.booleanOrNull ?: false,
            onCheckedChange = onToggle,
        )
        "enum" -> GroupedRow(
            title = def.label,
            value = def.options.firstOrNull { it.first == value.text() }?.second ?: value.text(),
            onClick = onEdit,
        )
        "secret" -> GroupedRow(
            title = def.label,
            value = value.text().takeIf { it.isNotEmpty() }?.let { "••••••" }
                ?: stringResource(MR.strings.media_setting_not_set),
            onClick = onEdit,
        )
        else -> GroupedRow(title = def.label, value = value.text().ifEmpty { null }, onClick = onEdit)
    }
}

@Composable
private fun SettingDialog(
    def: MediaSettingDef,
    current: JsonElement,
    onDismissRequest: () -> Unit,
    onConfirm: (JsonElement?) -> Unit,
) {
    if (def.type == "enum") {
        AlertDialog(
            onDismissRequest = onDismissRequest,
            title = { Text(def.label) },
            text = {
                androidx.compose.foundation.layout.Column {
                    def.options.forEach { (value, label) ->
                        GroupedRow(
                            title = label,
                            chevron = false,
                            trailing = { RadioButton(selected = current.text() == value, onClick = null) },
                            onClick = { onConfirm(JsonPrimitive(value)) },
                        )
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
        return
    }
    val number = def.type == "number"
    var text by remember { mutableStateOf(if (def.isSecret) "" else current.text()) }
    AlertDialog(
        onDismissRequest = onDismissRequest,
        title = { Text(def.label) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                singleLine = true,
                visualTransformation = if (def.isSecret) PasswordVisualTransformation() else VisualTransformation.None,
                keyboardOptions = KeyboardOptions(
                    keyboardType = when {
                        number -> KeyboardType.Number
                        def.isSecret -> KeyboardType.Password
                        else -> KeyboardType.Text
                    },
                ),
            )
        },
        confirmButton = {
            TextButton(
                onClick = {
                    val value = when {
                        text.isEmpty() -> null
                        number -> text.toDoubleOrNull()?.let {
                            if (it % 1.0 == 0.0) JsonPrimitive(it.toLong()) else JsonPrimitive(it)
                        }
                        else -> JsonPrimitive(text)
                    }
                    onConfirm(value)
                },
            ) { Text(stringResource(MR.strings.action_ok)) }
        },
        dismissButton = { TextButton(onClick = onDismissRequest) { Text(stringResource(MR.strings.action_cancel)) } },
    )
}
