package mihon.feature.media.stremio.ui

import androidx.compose.animation.AnimatedVisibility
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import eu.kanade.presentation.components.AdaptiveSheet
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.stremio.AddonPreview
import mihon.feature.media.stremio.StremioManifestException
import mihon.feature.media.stremio.StremioRoutes
import mihon.feature.media.stremio.StremioUrlException
import mihon.feature.media.ui.mediaErrorMessage
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.IosColors

/**
 * Add an add-on: paste its URL (`stremio://` links and URLs without `/manifest.json` work), look at the preview card,
 * then install. A URL for an installed add-on updates it, which is how a reconfigured add-on gets its new URL.
 */
@Composable
fun AddAddonSheet(onDismissRequest: () -> Unit, initialUrl: String = "") {
    val context = LocalContext.current
    val manager = context.appGraph.stremioAddonManager
    val installed by manager.addons.collectAsState()
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    var url by remember { mutableStateOf(initialUrl) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<AddonPreview?>(null) }
    var installing by remember { mutableStateOf(false) }

    fun load() {
        if (url.isBlank() || loading) return
        loading = true
        error = null
        preview = null
        scope.launch {
            try {
                preview = manager.preview(url)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = when (e) {
                    is StremioUrlException -> context.stringResource(MR.strings.stremio_error_url)
                    is StremioManifestException -> context.stringResource(MR.strings.stremio_error_manifest)
                    else -> mediaErrorMessage(context, e)
                }
            }
            loading = false
        }
    }

    AdaptiveSheet(onDismissRequest = onDismissRequest) {
        Column(
            Modifier
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 16.dp),
        ) {
            Text(stringResource(MR.strings.stremio_add_addon), style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(4.dp))
            Text(
                stringResource(MR.strings.stremio_add_hint),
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
                    if (url.isEmpty()) {
                        Text(
                            "https://…/manifest.json",
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
                        )
                    }
                    BasicTextField(
                        value = url,
                        onValueChange = {
                            url = it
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
                if (url.isEmpty()) {
                    TextButton(
                        onClick = {
                            clipboard.getText()?.text?.trim()?.takeIf { it.isNotEmpty() }?.let {
                                url = it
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
            AnimatedVisibility(visible = preview != null) {
                preview?.let { current ->
                    val replaces = current.replaces(installed.orEmpty())
                    Column(Modifier.padding(top = 16.dp)) {
                        PreviewCard(current)
                        Spacer(Modifier.height(16.dp))
                        // The preview replaces the button the remote was on: Install takes focus, or the remote
                        // is left with nothing focused.
                        val installFocus = remember { FocusRequester() }
                        LaunchedEffect(current) {
                            repeat(5) {
                                withFrameNanos {}
                                if (runCatching {
                                        installFocus.requestFocus()
                                    }.getOrDefault(false)
                                ) {
                                    return@LaunchedEffect
                                }
                            }
                        }
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(48.dp)
                                .focusRequester(installFocus)
                                .clip(CircleShape)
                                .background(MaterialTheme.colorScheme.primary)
                                .clickable(role = Role.Button, enabled = !installing) {
                                    installing = true
                                    scope.launch {
                                        try {
                                            manager.install(current)
                                        } catch (e: CancellationException) {
                                            throw e
                                        } catch (e: Exception) {
                                            error = mediaErrorMessage(context, e)
                                            installing = false
                                            return@launch
                                        }
                                        context.toast(
                                            context.stringResource(
                                                if (replaces !=
                                                    null
                                                ) {
                                                    MR.strings.stremio_updated
                                                } else {
                                                    MR.strings.stremio_added
                                                },
                                                current.manifest.name,
                                            ),
                                        )
                                        onDismissRequest()
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                stringResource(
                                    if (replaces !=
                                        null
                                    ) {
                                        MR.strings.stremio_update
                                    } else {
                                        MR.strings.action_install
                                    },
                                ),
                                style = MaterialTheme.typography.titleSmall,
                                color = MaterialTheme.colorScheme.onPrimary,
                            )
                        }
                        if (replaces != null) {
                            Text(
                                stringResource(MR.strings.stremio_replaces, replaces.name),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(top = 8.dp).align(Alignment.CenterHorizontally),
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PreviewCard(preview: AddonPreview) {
    val manifest = preview.manifest
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.05f))
            .padding(16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            AddonLogo(manifest.logo, Modifier.size(48.dp))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(manifest.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                Text(
                    listOf(
                        "v${manifest.version}",
                        StremioRoutes.baseUrl(preview.url).substringAfter("://").substringBefore('/'),
                    )
                        .joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        manifest.description?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.padding(top = 12.dp),
                maxLines = 4,
            )
        }
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.padding(top = 12.dp),
        ) {
            manifest.types.forEach { Capsule(typeLabel(it)) }
            manifest.resourceNames.distinct().forEach { name ->
                resourceLabel(name)?.let { Capsule(it, tinted = true) }
            }
        }
        if (manifest.configurationRequired) {
            Text(
                stringResource(MR.strings.stremio_configuration_required),
                style = MaterialTheme.typography.bodySmall,
                color = IosColors.Orange,
                modifier = Modifier.padding(top = 10.dp),
            )
        }
    }
}

@Composable
fun resourceLabel(name: String): String? = when (name) {
    "catalog" -> stringResource(MR.strings.stremio_resource_catalogs)
    "meta" -> stringResource(MR.strings.stremio_resource_meta)
    "stream" -> stringResource(MR.strings.stremio_resource_streams)
    "subtitles" -> stringResource(MR.strings.stremio_resource_subtitles)
    else -> null
}

@Composable
fun Capsule(text: String, tinted: Boolean = false) {
    val color = if (tinted) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        color = color,
        modifier = Modifier
            .clip(CircleShape)
            .background(color.copy(alpha = 0.12f))
            .padding(horizontal = 10.dp, vertical = 4.dp),
    )
}
