package mihon.feature.transfer

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.delay
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import kotlin.system.exitProcess

/** TV: Settings › Transfer from phone. Shows the QR code while a one-time server waits for the phone. */
object ReceiveFromPhoneScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        Scaffold(
            topBar = { AppBar(title = stringResource(MR.strings.transfer_receive_title), navigateUp = navigator::pop) },
        ) { padding ->
            Box(Modifier.fillMaxSize().padding(padding).padding(24.dp), contentAlignment = Alignment.Center) {
                ReceiveContent()
            }
        }
    }
}

@Composable
private fun ReceiveContent() {
    val context = LocalContext.current
    val state by TransferReceiver.state.collectAsState()
    var generation by remember { mutableIntStateOf(0) }
    when (val current = state) {
        TransferReceiver.State.Idle -> key(generation) { Offer(onNewCode = { generation++ }) }
        TransferReceiver.State.Applying -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator()
            Text(stringResource(MR.strings.transfer_receiving), Modifier.padding(top = 16.dp))
        }
        is TransferReceiver.State.Installing -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator()
            Text(
                stringResource(MR.strings.transfer_installing, current.done + 1, current.total),
                Modifier.padding(top = 16.dp),
            )
        }
        is TransferReceiver.State.Done -> Done(
            summary = current.summary,
            onInstall = { TransferReceiver.installExtensions(context) },
            onRestart = { restartApp(context) },
        )
        is TransferReceiver.State.Failed -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(stringResource(MR.strings.transfer_failed, current.message))
            Button(onClick = { TransferReceiver.reset() }, Modifier.padding(top = 16.dp)) {
                Text(stringResource(MR.strings.transfer_new_code))
            }
        }
    }
}

@Composable
private fun Offer(onNewCode: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val session = remember { TransferSession() }
    val address = remember { LanAddress.current() }
    if (address == null) {
        Text(stringResource(MR.strings.transfer_no_network))
        return
    }
    var qr by remember { mutableStateOf<ImageBitmap?>(null) }
    DisposableEffect(session) {
        val server = TransferServer(session, address, scope) { plain ->
            TransferReceiver.apply(context, plain)
        }
        val port = runCatching { server.start() }.getOrNull()
        qr = port?.let { qrBitmap(session.invite(address.hostAddress.orEmpty(), it).toUri()) }
        onDispose { server.stop() }
    }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(session) {
        while (now <= session.expiresAt) {
            delay(1_000)
            now = System.currentTimeMillis()
        }
    }
    val expired = now > session.expiresAt
    val code: @Composable (Dp) -> Unit = { size ->
        Box(
            Modifier.size(size).clip(RoundedCornerShape(16.dp)).background(Color.White).padding(12.dp),
            contentAlignment = Alignment.Center,
        ) {
            val bitmap = qr
            if (bitmap != null && !expired) {
                Image(
                    bitmap,
                    contentDescription = null,
                    filterQuality = FilterQuality.None,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    }
    val steps: @Composable (Alignment.Horizontal) -> Unit = { alignment ->
        Column(
            Modifier.widthIn(max = 420.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            horizontalAlignment = alignment,
        ) {
            Text(stringResource(MR.strings.transfer_receive_summary), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(MR.strings.transfer_receive_steps), style = MaterialTheme.typography.bodyMedium)
            if (expired) {
                Text(stringResource(MR.strings.transfer_receive_expired), color = MaterialTheme.colorScheme.error)
                Button(onClick = onNewCode) { Text(stringResource(MR.strings.transfer_new_code)) }
            } else {
                val left = (session.expiresAt - now).coerceAtLeast(0) / 1000
                Text(
                    stringResource(MR.strings.transfer_receive_expires, "%d:%02d".format(left / 60, left % 60)),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
    // Side by side on a full screen; stacked in the TV settings' narrower detail pane.
    BoxWithConstraints {
        if (maxWidth >= 640.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(32.dp), verticalAlignment = Alignment.CenterVertically) {
                code(260.dp)
                steps(Alignment.Start)
            }
        } else {
            val size = minOf(220.dp, maxHeight * 0.5f)
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                code(size)
                steps(Alignment.CenterHorizontally)
            }
        }
    }
}

@Composable
private fun Done(summary: TransferSummary, onInstall: () -> Unit, onRestart: () -> Unit) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(MR.strings.transfer_done), style = MaterialTheme.typography.headlineSmall)
        Text(stringResource(MR.strings.transfer_done_titles, summary.titles))
        if (summary.trackers.isNotEmpty()) {
            Text(stringResource(MR.strings.transfer_done_trackers, summary.trackers.joinToString(", ")))
        }
        if (summary.addons > 0) Text(stringResource(MR.strings.transfer_done_addons, summary.addons))
        if (summary.mediaSources > 0) {
            Text(stringResource(MR.strings.transfer_done_media_sources, summary.mediaSources))
        }
        if (summary.mangaSources > 0) {
            Text(stringResource(MR.strings.transfer_done_manga_sources, summary.mangaSources))
        }
        if (summary.extensionRepos > 0) Text(stringResource(MR.strings.transfer_done_repos, summary.extensionRepos))
        if (summary.extensionsInstalled > 0) {
            Text(stringResource(MR.strings.transfer_done_extensions, summary.extensionsInstalled))
        }
        if (summary.needsLogin.isNotEmpty()) {
            Text(stringResource(MR.strings.transfer_done_login, summary.needsLogin.joinToString(", ")))
        }
        if (summary.skipped.isNotEmpty()) {
            Text(
                stringResource(MR.strings.transfer_done_skipped, summary.skipped.joinToString(", ")),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (summary.extensionsToInstall.isNotEmpty()) {
                Button(onClick = onInstall) {
                    Text(stringResource(MR.strings.transfer_install_extensions, summary.extensionsToInstall.size))
                }
            }
            // Trackers keep their logins in memory: a restart makes them pick up the new ones
            Button(onClick = onRestart) { Text(stringResource(MR.strings.transfer_restart)) }
        }
    }
}

internal fun qrBitmap(text: String): ImageBitmap {
    val matrix = QRCodeWriter().encode(
        text,
        BarcodeFormat.QR_CODE,
        0,
        0,
        mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0),
    )
    val bitmap = Bitmap.createBitmap(matrix.width, matrix.height, Bitmap.Config.ARGB_8888)
    for (x in 0 until matrix.width) {
        for (y in 0 until matrix.height) {
            bitmap.setPixel(x, y, if (matrix[x, y]) android.graphics.Color.BLACK else android.graphics.Color.WHITE)
        }
    }
    return bitmap.asImageBitmap()
}

private fun restartApp(context: Context) {
    val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        ?: context.packageManager.getLeanbackLaunchIntentForPackage(context.packageName)
        ?: return
    context.startActivity(Intent.makeRestartActivityTask(intent.component))
    exitProcess(0)
}
