package app.meetifyy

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
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the app process (and so its Socket.IO connection) alive while an
 * Instant Match search, or a match waiting for an answer, is on and the app
 * is in the background.
 *
 * Owner decision 2026-11-28: a search keeps working after the app is put in
 * the background, and stops only when the app process is gone. So:
 *  - started (from the foreground, when the search starts) by
 *    [BackgroundSearchChannel], stopped when the search ends;
 *  - `stopWithTask` in the manifest and [onTaskRemoved] end it when the app
 *    is swiped away, after which the process dies, the socket closes and the
 *    server ends the search a minute later (InstantMatchService.abandonIfGone).
 *
 * The notification is the one Android requires for a foreground service:
 * silent, ongoing, with Stop. A match found while in the background arrives
 * as its own push from the server.
 */
class BackgroundSearchService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_REQUESTED) {
            // The notification's Stop: the app cancels the search, which
            // stops this service through the channel.
            BackgroundSearchChannel.notifyStopRequested()
            stopSelfSafely()
            return START_NOT_STICKY
        }
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: DEFAULT_TEXT
        ensureChannel(this)
        val notification = buildNotification(text)
        try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                } else {
                    0
                },
            )
        } catch (_: Exception) {
            // Refused (started from the background, or the type is not
            // allowed): the search still runs while the app is in front.
            stopSelfSafely()
        }
        // Never restarted by the system: a search is not worth reviving after
        // the process was killed, and the server has ended it by then.
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelfSafely()
        super.onTaskRemoved(rootIntent)
    }

    private fun stopSelfSafely() {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun buildNotification(text: String): Notification {
        val open = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            // Opens the sheet, as a push tap does.
            putExtra("v", "1")
            putExtra("t", "instantMatch")
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopPending = PendingIntent.getService(
            this,
            1,
            Intent(this, BackgroundSearchService::class.java).setAction(ACTION_STOP_REQUESTED),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setColor(ContextCompat.getColor(this, R.color.notificationAccent))
            .setContentTitle("Instant Match")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openPending)
            .addAction(0, "Stop searching", stopPending)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "instant_match_search"
        private const val NOTIFICATION_ID = 7301
        private const val EXTRA_TEXT = "text"
        private const val ACTION_STOP_REQUESTED = "app.meetifyy.STOP_SEARCH"
        private const val DEFAULT_TEXT = "Searching for a match…"

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_ID) != null) return
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Instant Match search",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Shown while a search runs in the background"
                    setShowBadge(false)
                },
            )
        }

        fun start(context: Context, text: String) {
            val intent = Intent(context, BackgroundSearchService::class.java)
                .putExtra(EXTRA_TEXT, text)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, BackgroundSearchService::class.java))
        }
    }
}
