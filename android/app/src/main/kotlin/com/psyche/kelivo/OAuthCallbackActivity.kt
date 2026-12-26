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
        // Only bring the app forward when the URI matches this attempt's scheme, host,
        // path and state, and the attempt started within the idle-return window.
        val isIdleReturn =
            !hadPending &&
                uri != null &&
                OAuthHandler.matchesIdleReturn(uri)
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
