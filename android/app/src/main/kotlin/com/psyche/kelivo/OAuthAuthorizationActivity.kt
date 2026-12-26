package com.psyche.kelivo

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.auth.AuthTabIntent

/** Owns browser results across recreation of the Flutter activity. */
class OAuthAuthorizationActivity : ComponentActivity() {
    private val requestId: String get() = intent.getStringExtra(SESSION_ID).orEmpty()
    private var customTabLaunchedAtMs: Long = 0L
    private var browserDetached: Boolean = false

    private val authLauncher = AuthTabIntent.registerActivityResultLauncher(this) { result ->
        if (result.resultCode == AuthTabIntent.RESULT_CANCELED) {
            OAuthHandler.cancelAuthorization(requestId)
        } else {
            OAuthHandler.completeAuthTab(
                requestId,
                if (result.resultCode == AuthTabIntent.RESULT_OK) result.resultUri else null,
            )
        }
        finish()
    }

    private val customTabLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) {
        // Many domestic OEM browsers (MIUI / HarmonyOS / ColorOS / OriginOS / UC / Quark)
        // declare CustomTabsService but immediately bounce the intent to their own
        // singleTask main browser window, returning RESULT_CANCELED within milliseconds
        // while the user is still logging in. Treat an immediate bounce as a detached
        // browser session instead of a user cancellation so the loopback listener stays alive.
        val elapsedMs = if (customTabLaunchedAtMs > 0L) {
            SystemClock.elapsedRealtime() - customTabLaunchedAtMs
        } else {
            Long.MAX_VALUE
        }
        if (elapsedMs < FAST_BOUNCE_WINDOW_MS) {
            browserDetached = true
            OAuthHandler.detachBrowser(requestId)
        } else {
            // A successful custom-scheme callback completes the session first.
            // Closing the browser without one is an explicit cancellation.
            OAuthHandler.cancelAuthorization(requestId)
        }
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!OAuthHandler.attachAuthorizationActivity(this, requestId)) {
            // Process death invalidates the in-memory PKCE request. A cold app
            // starts a fresh sign-in instead of accepting an orphaned callback.
            finish()
        }
    }

    override fun onDestroy() {
        // The window can finish before a browser activity result is delivered.
        // Configuration recreation and detached OEM browser handoffs keep the request alive.
        if (isFinishing && !isChangingConfigurations && !browserDetached) {
            OAuthHandler.cancelAuthorization(requestId)
        }
        super.onDestroy()
    }

    fun launchAuthTab(tab: AuthTabIntent, uri: Uri, scheme: String) {
        tab.launch(authLauncher, uri, scheme)
    }

    fun launchCustomTab(intent: Intent) {
        customTabLaunchedAtMs = SystemClock.elapsedRealtime()
        customTabLauncher.launch(intent)
    }

    companion object {
        const val SESSION_ID = "oauth.sessionId"
        private const val FAST_BOUNCE_WINDOW_MS = 2500L
    }
}
