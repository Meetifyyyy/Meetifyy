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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine

/**
 * Keeps the app process (and so its Socket.IO connection) alive while an
 * Instant Match search, or a match waiting for an answer, is on and the app
 * is in the background.
 *
 * Owner decisions 2026-11-28: a search keeps working in the background AND
 * after the app is closed (swiped away from Recents), and its notification
 * stays until the search ends. So:
 *  - started (from the foreground, when the search starts) by
 *    [BackgroundSearchChannel], stopped when the search ends;
 *  - `stopWithTask="false"`: closing the app does not stop it. MainActivity
 *    hands its Flutter engine to [retainEngine] instead of destroying it, so
 *    Dart, and the socket that holds the search, keep running with no UI.
 *    Reopening the app takes that engine back ([takeRetainedEngine]); a
 *    search that ends while the app is closed destroys it ([onDestroy]);
 *  - the notification cannot be cleared: it is ongoing (immune to "Clear
 *    all"), and since Android 14 lets a swipe dismiss even that, its delete
 *    intent posts it again at once.
 *
 * "Stop searching":
 *  - app open or in the background: the search ends, the app stays;
 *  - app closed: the notification goes at once, Dart sends the cancel, then
 *    the engine and the process end. Any other end of the search while the
 *    app is closed (matched, time up) ends them the same way.
 *
 * The server still ends a search after 30 minutes, and "Stop searching" is
 * always on the notification, so a forgotten search cannot run for good.
 * A match found in the background also arrives as its own push.
 */
class BackgroundSearchService : Service() {
    private val handler = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_REQUESTED) {
            // The notification's Stop. Dart cancels the search (queue:cancel)
            // and then stops this service through the channel.
            BackgroundSearchChannel.notifyStopRequested()
            if (retainedEngine == null) {
                // The app is open or in the background: only the search
                // ends, the app carries on.
                stopSelfSafely()
            } else {
                // The app was closed: hide the notification now, but keep the
                // headless engine until Dart has sent the cancel. Its stop()
                // ends the service, and onDestroy then ends the engine and the
                // process. The fallback covers a Dart side that never answers.
                running = false
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                handler.postDelayed({ stopSelf() }, STOP_FALLBACK_MS)
            }
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_REPOST) {
            // The user swiped the notification away (allowed for foreground
            // services since Android 14): it stays while the search runs.
            if (running) {
                getSystemService(NotificationManager::class.java)
                    ?.notify(NOTIFICATION_ID, buildNotification(currentText))
            }
            return START_NOT_STICKY
        }
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: DEFAULT_TEXT
        currentText = text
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
            running = true
        } catch (_: Exception) {
            // Refused (started from the background, or the type is not
            // allowed): the search still runs while the app is in front.
            stopSelfSafely()
        }
        // Never restarted by the system: a search is not worth reviving after
        // the process was killed, and the server has ended it by then.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacksAndMessages(null)
        val engine = retainedEngine
        retainedEngine = null
        super.onDestroy()
        if (engine != null) {
            // The search ended (Stop, matched, or its time ran out) while the
            // app was closed: nothing is left to run, so the app goes away as
            // if it had been swiped away with no search on.
            BackgroundSearchChannel.unregister()
            engine.destroy()
            android.os.Process.killProcess(android.os.Process.myPid())
        }
    }

    private fun stopSelfSafely() {
        running = false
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
        val repostPending = PendingIntent.getService(
            this,
            2,
            Intent(this, BackgroundSearchService::class.java).setAction(ACTION_REPOST),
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
            .setDeleteIntent(repostPending)
            .addAction(0, "Stop searching", stopPending)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "instant_match_search"
        private const val NOTIFICATION_ID = 7301
        private const val EXTRA_TEXT = "text"
        private const val ACTION_STOP_REQUESTED = "app.meetifyy.STOP_SEARCH"
        private const val ACTION_REPOST = "app.meetifyy.REPOST_SEARCH"
        private const val DEFAULT_TEXT = "Searching for a match..."
        private const val STOP_FALLBACK_MS = 5_000L

        /** True while the service is in the foreground for a search. */
        @Volatile
        var running = false
            private set

        private var currentText = DEFAULT_TEXT

        /** The engine MainActivity left behind when it was closed mid-search. */
        private var retainedEngine: FlutterEngine? = null

        /**
         * Called by MainActivity as it is destroyed. True when a search is
         * running and the engine must outlive the activity; the caller must
         * then not destroy it.
         */
        fun retainEngine(engine: FlutterEngine): Boolean {
            if (!running) return false
            retainedEngine = engine
            return true
        }

        /** The engine kept for a running search, handed back to a new activity. */
        fun takeRetainedEngine(): FlutterEngine? = retainedEngine.also { retainedEngine = null }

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
