package mihon.feature.account

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import cafe.adriel.voyager.navigator.Navigator
import eu.kanade.tachiyomi.ui.main.MainActivity
import eu.kanade.tachiyomi.util.system.toast
import mihon.app.di.appGraph
import tachiyomi.i18n.MR

/**
 * Receives `yorin://` links: the browser's sign-in redirect (finished here, so the Custom Tab closes and the app
 * comes back where it was) and `yorin://login?code=` from another device's QR code (passed on to [MainActivity]).
 */
class AccountLinkActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent.data
        val account = appGraph.yorinAccount
        val forward = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (uri != null && account.isAuthCallback(uri)) {
            account.finishSignIn(uri.toString())
        } else if (uri != null) {
            forward.setAction(Intent.ACTION_VIEW).setData(uri)
        }
        startActivity(forward)
        finish()
    }
}

object AccountLinks {

    /** [MainActivity]'s part: `yorin://login?code=` opens the approve screen. */
    fun handle(activity: Activity, uri: Uri, navigator: Navigator) {
        val code = activity.appGraph.yorinAccount.loginCode(uri)
        if (code == null) {
            activity.toast(MR.strings.account_scan_invalid)
        } else {
            navigator.push(ApproveLoginScreen(code))
        }
    }
}
