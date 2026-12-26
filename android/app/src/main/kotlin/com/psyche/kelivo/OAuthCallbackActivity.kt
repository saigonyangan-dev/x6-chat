package com.psyche.kelivo

import android.app.Activity
import android.content.Intent
import android.os.Bundle

class OAuthCallbackActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleCallback(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleCallback(intent)
    }

    private fun handleCallback(intent: Intent?) {
        val uri = intent?.data
        val hadPending = OAuthHandler.hasPendingAuthorization()
        val delivered = uri?.let(OAuthHandler::handleCallback) == true
        // When sign-in used the external browser fallback (vivo/iQOO or detached OEM
        // browser), or the loopback callback already completed and cleared pendingResult,
        // tapping "Return to X6 Chat" on the loopback HTML page still hits this activity.
        // Only fall back when no active native authorization is pending, so an invalid
        // or forged callback during an active session cannot hijack MainActivity.
        val isIdleReturn =
            !hadPending &&
                uri != null &&
                uri.scheme.equals(BuildConfig.OAUTH_CALLBACK_SCHEME, ignoreCase = true) &&
                uri.host.equals("mcp-oauth-callback", ignoreCase = true) &&
                !uri.getQueryParameter("state").isNullOrEmpty()
        if (delivered || isIdleReturn) {
            // Let Android resolve the existing singleTask activity. AppTask's
            // explicit task insertion rejects a singleTask target and crashes.
            startActivity(
                Intent(this, MainActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    )
                },
            )
        }
        finish()
    }
}
