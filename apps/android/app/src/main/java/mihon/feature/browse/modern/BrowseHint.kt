package mihon.feature.browse.modern

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import mihon.app.di.appGraph
import mihon.icons.materialsymbols.MaterialSymbols
import mihon.icons.materialsymbols.rounded.Close
import mihon.icons.materialsymbols.roundedfilled.ViewCompact
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.LocalFloatingBarInset
import tachiyomi.presentation.core.i18n.stringResource
import tachiyomi.presentation.core.theme.card

/**
 * Browse in the user's style: [modern] or [traditional]. Counts the visit (once per launch) and, on Traditional,
 * floats the one-time "Try the new Browse" card over the tab bar.
 */
@Composable
fun StyledBrowse(traditional: @Composable () -> Unit, modern: @Composable () -> Unit) {
    val context = LocalContext.current
    val preferences = context.appGraph.browseStylePreferences
    val style by remember { preferences.styleChanges() }.collectAsStateWithLifecycle(preferences.style())
    var hint by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        preferences.recordVisit()
        val installedAt = runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).firstInstallTime
        }.getOrNull()
        hint = preferences.showsHint(installedAt, System.currentTimeMillis())
        if (hint) preferences.hintShown()
    }
    Box(Modifier.fillMaxSize()) {
        if (style == BrowseStyle.MODERN) modern() else traditional()
        BrowseHint(
            visible = hint && style == BrowseStyle.TRADITIONAL,
            onTry = {
                hint = false
                preferences.setStyle(BrowseStyle.MODERN)
            },
            onDismiss = {
                hint = false
                preferences.hintDismissed.set(true)
            },
        )
    }
}

@Composable
private fun BoxScope.BrowseHint(visible: Boolean, onTry: () -> Unit, onDismiss: () -> Unit) {
    AnimatedVisibility(
        visible = visible,
        modifier = Modifier
            .align(Alignment.BottomCenter)
            .navigationBarsPadding()
            .padding(bottom = LocalFloatingBarInset.current + 8.dp, start = 16.dp, end = 16.dp),
        enter = slideInVertically { it } + fadeIn(),
        exit = slideOutVertically { it } + fadeOut(),
    ) {
        val accent = MaterialTheme.colorScheme.primary
        Row(
            Modifier
                .fillMaxWidth()
                .shadow(10.dp, RoundedCornerShape(20.dp))
                .background(MaterialTheme.colorScheme.card, RoundedCornerShape(20.dp))
                .padding(start = 16.dp, end = 4.dp, top = 12.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier
                    .size(40.dp)
                    .background(accent, RoundedCornerShape(10.dp)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    MaterialSymbols.RoundedFilled.ViewCompact,
                    null,
                    tint = Color.White,
                    modifier = Modifier.size(24.dp),
                )
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    stringResource(MR.strings.browse_hint_title),
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    stringResource(MR.strings.browse_hint_body),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            TextButton(onClick = onTry) {
                Text(stringResource(MR.strings.browse_hint_try), fontWeight = FontWeight.SemiBold)
            }
            IconButton(onClick = onDismiss) {
                Icon(MaterialSymbols.Rounded.Close, contentDescription = stringResource(MR.strings.action_close))
            }
        }
    }
}
