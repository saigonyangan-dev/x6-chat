package com.psyche.kelivo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Lightweight foreground keep-alive service active only while an OAuth loopback
 * login is in progress. Prevents Android 12+ Cached Apps Freezer and domestic
 * OEM ROMs (OriginOS / MIUI / HyperOS / ColorOS / HarmonyOS) from freezing the
 * 127.0.0.1 loopback callback server when the user switches to an external
 * browser or SMS/WeChat for a verification code.
 */
class OAuthKeepAliveService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var stopping = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        stopping = false
        try {
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            if (intent?.action == ACTION_STOP) {
                stopKeepAlive()
                return START_NOT_STICKY
            }
            acquireWakeLock()
        } catch (_: RuntimeException) {
            stopKeepAlive()
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopKeepAlive()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopKeepAlive()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(PowerManager::class.java) ?: return
        wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "X6Chat:OAuthKeepAlive",
        ).apply {
            setReferenceCounted(false)
            acquire(MAX_WAKELOCK_MS)
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let {
            if (it.isHeld) {
                try {
                    it.release()
                } catch (_: RuntimeException) {
                }
            }
        }
        wakeLock = null
    }

    private fun stopKeepAlive() {
        if (stopping) return
        stopping = true
        releaseWakeLock()
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } catch (_: RuntimeException) {
        }
        stopSelf()
    }

    private fun buildNotification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager != null) {
            val existing = manager.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "X6 登录授权",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(BuildConfig.APP_DISPLAY_NAME)
            .setContentText("正在等待浏览器完成登录授权…")
            .setOngoing(true)
            .setContentIntent(pendingIntent)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "x6_oauth_keepalive"
        private const val NOTIFICATION_ID = 4109
        private const val ACTION_START = "ai.x6.chat.oauth.START_KEEP_ALIVE"
        private const val ACTION_STOP = "ai.x6.chat.oauth.STOP_KEEP_ALIVE"
        private const val MAX_WAKELOCK_MS = 10 * 60 * 1000L

        fun start(context: Context): Boolean {
            val app = context.applicationContext
            val intent = Intent(app, OAuthKeepAliveService::class.java).setAction(ACTION_START)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
                true
            } catch (_: RuntimeException) {
                false
            }
        }

        fun stop(context: Context) {
            val app = context.applicationContext
            try {
                app.stopService(Intent(app, OAuthKeepAliveService::class.java))
            } catch (_: RuntimeException) {
            }
        }
    }
}
