package mihon.feature.media.nuvio.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.nuvio.NuvioManifestException
import mihon.feature.media.nuvio.NuvioPlugins
import mihon.feature.media.nuvio.NuvioRepositoryRefused
import mihon.feature.media.nuvio.PluginLinkException
import mihon.feature.media.nuvio.PluginLinkPreview
import mihon.feature.media.nuvio.PluginProviderView
import mihon.feature.media.nuvio.PluginRepoPreview
import mihon.feature.media.nuvio.PluginRepoView
import mihon.feature.media.stremio.ui.AddonLogo
import mihon.feature.media.stremio.ui.Capsule
import mihon.feature.media.ui.mediaErrorMessage
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Add
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.IosSwitch
import tachiyomi.presentation.core.i18n.pluralStringResource
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.screens.LoadingScreen
import tachiyomi.presentation.core.theme.GroupedSectionFooter
import tachiyomi.presentation.core.theme.GroupedSectionHeader
import tachiyomi.presentation.core.theme.IosColors
import tachiyomi.presentation.core.theme.groupedRow

/**
 * Extensions & Add-ons › Plugins: Nuvio-format plugin repositories (docs/NUVIO_PLUGINS.md), each with its plugins and
 * their switches, Update and Remove; then the user's TMDB API key.
 */
@Composable
fun NuvioPluginsContent(startAdding: Boolean = false) {
    val plugins = LocalContext.current.appGraph.nuvioPlugins
    val scope = rememberCoroutineScope()
    val repos by plugins.repos.collectAsState()
    var adding by rememberSaveable { mutableStateOf(startAdding) }
    var removing by remember { mutableStateOf<PluginRepoView?>(null) }
    var updating by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { plugins.start() }

    val loaded = repos ?: run {
        LoadingScreen()
        return
    }

    LazyColumn(contentPadding = PaddingValues(bottom = 32.dp), modifier = Modifier.fillMaxSize()) {
        item(key = "add") { AddButton { adding = true } }
        if (loaded.isEmpty()) {
            item(key = "empty") {
                Column(Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 24.dp)) {
                    Text(stringResource(MR.strings.nuvio_no_repos), style = MaterialTheme.typography.titleMedium)
                    Text(
                        stringResource(MR.strings.nuvio_no_repos_description),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        loaded.forEach { repo ->
            item(key = "header:${repo.url}") {
                GroupedSectionHeader(repo.manifest.name) {
                    if (updating == repo.url) {
                        CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp)
                    } else {
                        Row {
                            Text(
                                stringResource(MR.strings.nuvio_update),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.clickable {
                                    updating = repo.url
                                    scope.launch {
                                        runCatching { plugins.update(repo.url) }
                                        updating = null
                                    }
                                },
                            )
                            Spacer(Modifier.width(16.dp))
                            Text(
                                stringResource(MR.strings.action_remove),
                                style = MaterialTheme.typography.bodySmall,
                                color = IosColors.Red,
                                modifier = Modifier.clickable { removing = repo },
                            )
                        }
                    }
                }
            }
            itemsIndexed(repo.providers, key = { _, p -> p.key }) { index, provider ->
                ProviderRow(
                    provider = provider,
                    modifier = Modifier.groupedRow(index, repo.providers.size),
                    onToggle = { enabled -> scope.launch { plugins.setEnabled(provider, enabled) } },
                )
            }
            item(key = "footer:${repo.url}") {
                val version = repo.manifest.version?.let { "v$it" }
                val format = stringResource(MR.strings.nuvio_skystream).takeIf { repo.manifest.isSkyStream }
                GroupedSectionFooter(listOfNotNull(repo.host, version, format).joinToString(" · "))
            }
        }
        item(key = "tmdb") { TmdbKeySection(plugins) }
        item(key = "footer") { GroupedSectionFooter(stringResource(MR.strings.nuvio_footer)) }
    }

    if (adding) AddPluginRepoSheet(onDismissRequest = { adding = false })
    removing?.let { repo ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(MR.strings.nuvio_remove_title, repo.manifest.name)) },
            text = { Text(stringResource(MR.strings.nuvio_remove_message)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        removing = null
                        scope.launch { plugins.remove(repo.url) }
                    },
                ) { Text(stringResource(MR.strings.nuvio_remove), color = IosColors.Red) }
            },
            dismissButton = {
                TextButton(onClick = { removing = null }) { Text(stringResource(MR.strings.action_cancel)) }
            },
        )
    }
}

@Composable
private fun ProviderRow(provider: PluginProviderView, modifier: Modifier, onToggle: (Boolean) -> Unit) {
    val entry = provider.entry
    val status = when {
        provider.unsupported -> stringResource(MR.strings.nuvio_not_on_android)
        provider.offByRepository -> stringResource(MR.strings.nuvio_off_by_repo)
        provider.error != null -> provider.error
        !provider.ready -> stringResource(MR.strings.nuvio_not_downloaded)
        else -> null
    }
    val details = listOfNotNull(
        entry.version?.let { "v$it" },
        entry.supportedTypes.ifEmpty { null }?.joinToString(", ") { it.value },
        entry.contentLanguage.ifEmpty { null }?.joinToString(", ") { it.uppercase() },
        if (entry.hasSettings) stringResource(MR.strings.nuvio_default_settings) else null,
    ).joinToString(" · ")
    Row(
        modifier = modifier.fillMaxWidth().heightIn(min = 60.dp).padding(start = 14.dp, end = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AddonLogo(entry.logo, Modifier.size(36.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Text(
                entry.name,
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                status ?: details,
                style = MaterialTheme.typography.bodySmall,
                color = if (provider.error != null && status == provider.error) {
                    IosColors.Orange
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                },
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        IosSwitch(
            checked = provider.enabled,
            onCheckedChange = onToggle.takeIf { !provider.unsupported && !provider.offByRepository },
        )
    }
}

@Composable
private fun TmdbKeySection(plugins: NuvioPlugins) {
    var saved by remember { mutableStateOf(plugins.tmdbApiKey.orEmpty()) }
    var key by remember { mutableStateOf(saved) }
    GroupedSectionHeader(stringResource(MR.strings.nuvio_tmdb_key))
    Row(
        modifier = Modifier.groupedRow(0, 1).fillMaxWidth().heightIn(min = 48.dp).padding(start = 16.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.weight(1f).padding(vertical = 12.dp)) {
            BasicTextField(
                value = key,
                onValueChange = { key = it },
                singleLine = true,
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (key.trim() != saved) {
            TextButton(
                onClick = {
                    plugins.tmdbApiKey = key
                    saved = key.trim()
                },
            ) { Text(stringResource(MR.strings.action_save)) }
        }
    }
    GroupedSectionFooter(stringResource(MR.strings.nuvio_tmdb_key_footer))
}

@Composable
private fun AddButton(onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .padding(start = 16.dp, end = 16.dp, top = 8.dp)
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f))
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(
            MaterialSymbols.Rounded.Add,
            null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(20.dp),
        )
        Spacer(Modifier.width(6.dp))
        Text(
            stringResource(MR.strings.nuvio_add_repo),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
        )
    }
}

/** Add a repository: paste its link, read the preview and the third-party note, then add it. */
@Composable
private fun AddPluginRepoSheet(onDismissRequest: () -> Unit) {
    val context = LocalContext.current
    val plugins = context.appGraph.nuvioPlugins
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    var link by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<PluginLinkPreview?>(null) }

    fun failure(e: Exception) = when (e) {
        is NuvioRepositoryRefused -> when (e.reason) {
            NuvioRepositoryRefused.Reason.CLOUDSTREAM -> context.stringResource(MR.strings.nuvio_error_cloudstream)
            NuvioRepositoryRefused.Reason.NO_MEDIA_PLUGINS ->
                context.stringResource(MR.strings.nuvio_error_no_media_plugins)
        }
        is PluginLinkException -> when (e.reason) {
            PluginLinkException.Reason.NO_REPO_FILE ->
                context.stringResource(MR.strings.nuvio_error_no_repo_file, e.where)
            PluginLinkException.Reason.EMPTY_BUNDLE -> context.stringResource(MR.strings.nuvio_error_empty_bundle)
        }
        is NuvioManifestException -> if (e.message.orEmpty().contains("manifest")) {
            context.stringResource(MR.strings.nuvio_error_manifest)
        } else {
            context.stringResource(MR.strings.nuvio_error_link)
        }
        else -> mediaErrorMessage(context, e)
    }

    fun load() {
        if (link.isBlank() || loading) return
        loading = true
        error = null
        preview = null
        scope.launch {
            try {
                preview = plugins.preview(link)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = failure(e)
            }
            loading = false
        }
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 16.dp)) {
            Text(stringResource(MR.strings.nuvio_add_repo), style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(4.dp))
            Text(
                stringResource(MR.strings.nuvio_add_hint),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(14.dp))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f))
                    .heightIn(min = 48.dp)
                    .padding(start = 14.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.weight(1f).padding(vertical = 12.dp)) {
                    if (link.isEmpty()) {
                        Text(
                            "https://…/manifest.json",
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
                        )
                    }
                    BasicTextField(
                        value = link,
                        onValueChange = {
                            link = it
                            preview = null
                            error = null
                        },
                        singleLine = true,
                        textStyle = MaterialTheme.typography.bodyLarge.copy(
                            color = MaterialTheme.colorScheme.onSurface,
                        ),
                        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                        keyboardActions = KeyboardActions(onGo = { load() }),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (link.isEmpty()) {
                    TextButton(
                        onClick = {
                            clipboard.getText()?.text?.trim()?.takeIf { it.isNotEmpty() }?.let {
                                link = it
                                load()
                            }
                        },
                    ) { Text(stringResource(MR.strings.stremio_paste)) }
                } else if (preview == null) {
                    TextButton(onClick = ::load, enabled = !loading) {
                        Text(stringResource(MR.strings.stremio_preview))
                    }
                }
            }
            error?.let {
                Text(
                    it,
                    color = IosColors.Red,
                    style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.padding(top = 8.dp, start = 4.dp),
                )
            }
            if (loading) {
                Box(Modifier.fillMaxWidth().padding(top = 24.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.5.dp)
                }
            }
            preview?.let { current ->
                current.repos.forEach { PreviewCard(it) }
                current.failures.forEach { (url, why) ->
                    Text(
                        stringResource(MR.strings.nuvio_bundle_failed, url.substringAfter("://"), why),
                        color = IosColors.Red,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.padding(top = 8.dp, start = 4.dp),
                    )
                }
                AddButton(
                    current,
                    onAdd = {
                        loading = true
                        scope.launch {
                            try {
                                current.repos.forEach { plugins.add(it.url) }
                                onDismissRequest()
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                error = failure(e)
                            }
                            loading = false
                        }
                    },
                )
            }
        }
    }
}

@Composable
private fun PreviewCard(preview: PluginRepoPreview) {
    val manifest = preview.manifest
    Column(Modifier.padding(top = 16.dp)) {
        Column(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.dp))
                .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.05f))
                .padding(16.dp),
        ) {
            Text(manifest.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                listOfNotNull(
                    manifest.version?.let { "v$it" },
                    manifest.author,
                    stringResource(MR.strings.nuvio_skystream).takeIf { manifest.isSkyStream },
                    preview.url.substringAfter("://").substringBefore('/'),
                ).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            manifest.description?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(top = 12.dp),
                    maxLines = 4,
                )
            }
            Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                manifest.providers.forEach { entry ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(entry.name, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                        if (!NuvioPlugins.defaultEnabled(entry)) Capsule(stringResource(MR.strings.stremio_off))
                    }
                }
            }
            Text(
                stringResource(MR.strings.nuvio_third_party),
                style = MaterialTheme.typography.bodySmall,
                color = IosColors.Orange,
                modifier = Modifier.padding(top = 12.dp),
            )
        }
    }
}

@Composable
private fun AddButton(preview: PluginLinkPreview, onAdd: () -> Unit) {
    val single = preview.repos.singleOrNull()
    Column {
        Spacer(Modifier.height(16.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.primary)
                .clickable(role = Role.Button, onClick = onAdd),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                when {
                    single == null -> pluralStringResource(
                        MR.plurals.nuvio_add_repos,
                        preview.repos.size,
                        preview.repos.size,
                    )
                    single.added -> stringResource(MR.strings.nuvio_update)
                    else -> stringResource(MR.strings.action_install)
                },
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onPrimary,
            )
        }
        if (single?.added == true) {
            Text(
                stringResource(MR.strings.nuvio_added),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 8.dp).align(Alignment.CenterHorizontally),
            )
        }
    }
}
