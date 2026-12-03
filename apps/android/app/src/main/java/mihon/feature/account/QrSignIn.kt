package mihon.feature.account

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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import eu.kanade.presentation.components.AppBar
import eu.kanade.presentation.util.Screen
import kotlinx.coroutines.delay
import mihon.app.di.appGraph
import mihon.feature.transfer.qrBitmap
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.components.material.Scaffold
import tachiyomi.presentation.core.i18n.stringResource
import yorin.account.AccountApi
import yorin.account.AccountError
import yorin.account.QrStart

/** A phone signing in with another, already signed-in phone. */
object QrSignInScreen : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        Scaffold(
            topBar = { AppBar(title = stringResource(MR.strings.account_sign_in_phone), navigateUp = navigator::pop) },
        ) { padding ->
            Box(Modifier.fillMaxSize().padding(padding).padding(24.dp), contentAlignment = Alignment.Center) {
                QrSignInContent(onSignedIn = navigator::pop)
            }
        }
    }
}

/**
 * The new device's side of "Sign in with your phone": a QR code of `yorin://login?code=…` with the pair code and a
 * countdown, polled every 2 s until a signed-in phone approves it.
 */
@Composable
fun QrSignInContent(onSignedIn: () -> Unit) {
    val context = LocalContext.current
    val account = remember { context.appGraph.yorinAccount }
    var generation by remember { mutableIntStateOf(0) }
    var start by remember { mutableStateOf<QrStart?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var expired by remember { mutableStateOf(false) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }

    LaunchedEffect(generation) {
        start = null
        error = null
        expired = false
        val qr = try {
            account.qrStart()
        } catch (e: Exception) {
            error = e.message
            return@LaunchedEffect
        }
        start = qr
        while (true) {
            delay(AccountApi.QR_POLL_MS)
            now = System.currentTimeMillis()
            if (now > qr.expiresAt) {
                expired = true
                return@LaunchedEffect
            }
            try {
                if (account.qrStep(qr.code)) {
                    onSignedIn()
                    return@LaunchedEffect
                }
            } catch (_: AccountError.Expired) {
                expired = true
                return@LaunchedEffect
            } catch (_: AccountError.Network) {
                // A dropped poll is retried on the next tick.
            } catch (e: Exception) {
                error = e.message
                return@LaunchedEffect
            }
        }
    }
    LaunchedEffect(start) {
        while (start != null && !expired) {
            delay(1_000)
            now = System.currentTimeMillis()
        }
    }

    val qr = start
    val bitmap = remember(qr) { qr?.let { qrBitmap(it.link) } }
    val code: @Composable (Dp) -> Unit = { size ->
        Box(
            Modifier.size(size).clip(RoundedCornerShape(16.dp)).background(Color.White).padding(12.dp),
            contentAlignment = Alignment.Center,
        ) {
            when {
                bitmap != null && !expired -> Image(
                    bitmap,
                    contentDescription = null,
                    filterQuality = FilterQuality.None,
                    modifier = Modifier.fillMaxSize(),
                )
                error == null && !expired -> CircularProgressIndicator()
            }
        }
    }
    val steps: @Composable (Alignment.Horizontal) -> Unit = { alignment ->
        Column(
            Modifier.widthIn(max = 420.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            horizontalAlignment = alignment,
        ) {
            Text(stringResource(MR.strings.account_tv_sign_in), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(MR.strings.account_tv_sign_in_steps), style = MaterialTheme.typography.bodyMedium)
            when {
                error != null -> {
                    Text(error.orEmpty(), color = MaterialTheme.colorScheme.error)
                    Button(onClick = { generation++ }) { Text(stringResource(MR.strings.account_new_code)) }
                }
                expired -> {
                    Text(stringResource(MR.strings.account_code_expired), color = MaterialTheme.colorScheme.error)
                    Button(onClick = { generation++ }) { Text(stringResource(MR.strings.account_new_code)) }
                }
                qr != null -> {
                    Text(
                        stringResource(MR.strings.account_pair_code, qr.pairCode),
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.SemiBold,
                    )
                    val left = (qr.expiresAt - now).coerceAtLeast(0) / 1000
                    Text(
                        stringResource(MR.strings.account_expires_in, "%d:%02d".format(left / 60, left % 60)),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
    // Side by side on a full screen; stacked in the TV settings' narrower detail pane and on phones.
    BoxWithConstraints {
        if (maxWidth >= 640.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(32.dp), verticalAlignment = Alignment.CenterVertically) {
                code(240.dp)
                steps(Alignment.Start)
            }
        } else {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                code(220.dp)
                steps(Alignment.CenterHorizontally)
            }
        }
    }
}

/** Phone: "Sign in on this device?" for a scanned or opened `yorin://login?code=` link. */
class ApproveLoginScreen(private val code: String) : Screen() {

    @Composable
    override fun Content() {
        val navigator = LocalNavigator.currentOrThrow
        val context = LocalContext.current
        val account = remember { context.appGraph.yorinAccount }
        val signedIn = account.state.value.signedIn
        var busy by remember { mutableStateOf(false) }
        var result by remember { mutableStateOf<Result<yorin.account.Approved>?>(null) }
        var approve by remember { mutableIntStateOf(0) }

        LaunchedEffect(approve) {
            if (approve == 0) return@LaunchedEffect
            busy = true
            result = runCatching { account.approve(code) }
            busy = false
        }

        Scaffold(
            topBar = { AppBar(title = stringResource(MR.strings.account_approve), navigateUp = navigator::pop) },
        ) { padding ->
            Column(
                Modifier.fillMaxSize().padding(padding).padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
            ) {
                val done = result?.getOrNull()
                val failed = result?.exceptionOrNull()
                when {
                    !signedIn -> Text(stringResource(MR.strings.account_needs_sign_in))
                    done != null -> {
                        Text(
                            stringResource(
                                MR.strings.account_approve_done,
                                done.deviceName,
                                platformName(done.platform),
                            ),
                            style = MaterialTheme.typography.titleMedium,
                        )
                        Text(
                            stringResource(MR.strings.account_approve_check, done.pairCode),
                            style = MaterialTheme.typography.headlineSmall,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Button(onClick = navigator::pop) { Text(stringResource(MR.strings.action_ok)) }
                    }
                    busy -> CircularProgressIndicator()
                    else -> {
                        Text(
                            stringResource(MR.strings.account_approve_question),
                            style = MaterialTheme.typography.bodyLarge,
                        )
                        if (failed != null) Text(failed.message.orEmpty(), color = MaterialTheme.colorScheme.error)
                        if (failed == null) {
                            Button(onClick = { approve++ }) { Text(stringResource(MR.strings.account_approve_action)) }
                        }
                    }
                }
            }
        }
    }
}
