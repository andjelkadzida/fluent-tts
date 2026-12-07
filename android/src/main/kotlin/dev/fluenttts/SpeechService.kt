package dev.fluenttts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder

/**
 * Keeps the app alive while it reads aloud in the background.
 *
 * Android stops background apps after a while unless they run a foreground
 * service with a visible notification. This is that service: it shows what
 * is being read, with a pause/play button, for as long as [SpeechEngine] is
 * speaking, and goes away shortly after speech ends.
 *
 * It is opt-in. The plugin's own manifest does not declare it, because a
 * foreground service comes with permissions and a Google Play declaration
 * that apps which never read in the background should not have to carry. An
 * app that wants it adds the entries in [SETUP] to its AndroidManifest.xml
 * and calls `configureAudio(backgroundPlayback: true)`.
 */
class SpeechService : Service() {

    companion object {
        /** What the app's AndroidManifest.xml needs, shown when it is missing. */
        const val SETUP =
            "Reading in the background needs these entries in the app's " +
                "android/app/src/main/AndroidManifest.xml. Inside <manifest>: " +
                "<uses-permission android:name=\"android.permission.FOREGROUND_SERVICE\" /> " +
                "<uses-permission android:name=\"android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK\" /> " +
                "and inside <application>: " +
                "<service android:name=\"dev.fluenttts.SpeechService\" " +
                "android:exported=\"false\" android:foregroundServiceType=\"mediaPlayback\" />"

        private const val CHANNEL_ID = "fluent_tts_reading"
        private const val NOTIFICATION_ID = 0x7715
        private const val ACTION_PAUSE = "dev.fluenttts.action.PAUSE"
        private const val ACTION_RESUME = "dev.fluenttts.action.RESUME"
        private const val EXTRA_TITLE = "dev.fluenttts.extra.TITLE"
        private const val EXTRA_PAUSED = "dev.fluenttts.extra.PAUSED"

        /** Whether the app declared the service and its permissions. */
        fun isSetUp(context: Context): Boolean {
            val declared = try {
                context.packageManager
                    .getServiceInfo(ComponentName(context, SpeechService::class.java), 0)
                true
            } catch (_: Exception) {
                false
            }
            if (!declared) return false
            val needed = ArrayList<String>()
            needed.add("android.permission.FOREGROUND_SERVICE")
            if (Build.VERSION.SDK_INT >= 34) {
                needed.add("android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK")
            }
            return needed.all {
                context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
            }
        }

        /**
         * Starts the service, or updates its notification if it is running.
         * Returns false if Android refused, which it does when an app tries
         * to start reading while it is already in the background.
         */
        fun show(context: Context, title: String, paused: Boolean): Boolean {
            val intent = Intent(context, SpeechService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_PAUSED, paused)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } catch (_: Exception) {
                false
            }
        }

        fun hide(context: Context) {
            try {
                context.stopService(Intent(context, SpeechService::class.java))
            } catch (_: Exception) {
                // Nothing to stop.
            }
        }
    }

    private var title = ""
    private var paused = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val engine = SpeechEngine.get(this)
        when (intent?.action) {
            // The buttons in the notification. The engine reports the new
            // state back through show(), which redraws the notification.
            ACTION_PAUSE -> engine.pauseFromSystem()
            ACTION_RESUME -> engine.resumeFromSystem()
            else -> if (intent != null) {
                title = intent.getStringExtra(EXTRA_TITLE) ?: title
                paused = intent.getBooleanExtra(EXTRA_PAUSED, paused)
            }
        }
        // Android requires this call soon after every start request.
        if (!enterForeground(buildNotification(engine))) stopSelf()
        return START_NOT_STICKY
    }

    private fun enterForeground(notification: Notification): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        true
    } catch (_: Exception) {
        false // not allowed right now; speech itself carries on
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(engine: SpeechEngine): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            createChannel()
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }

        val style = Notification.MediaStyle().setShowActionsInCompactView(0)
        engine.mediaSessionToken()?.let { style.setMediaSession(it) }

        val button = if (paused) {
            action(android.R.drawable.ic_media_play, getString(R.string.fluent_tts_play), ACTION_RESUME)
        } else {
            action(android.R.drawable.ic_media_pause, getString(R.string.fluent_tts_pause), ACTION_PAUSE)
        }

        builder
            .setSmallIcon(applicationInfo.icon.takeIf { it != 0 } ?: android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setOngoing(!paused)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setStyle(style)
            .addAction(button)

        // Tapping the notification brings the app back.
        packageManager.getLaunchIntentForPackage(packageName)?.let { launch ->
            builder.setContentIntent(
                PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE),
            )
        }
        return builder.build()
    }

    private fun action(icon: Int, label: String, action: String): Notification.Action {
        val intent = Intent(this, SpeechService::class.java).setAction(action)
        val pending = PendingIntent.getService(
            this,
            action.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Action.Builder(Icon.createWithResource(this, icon), label, pending)
            .build()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // Low importance: visible, but silent. It must never make a sound of
        // its own while the app is speaking. Creating a channel that exists
        // only renames it, which keeps the name in the device's language.
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                getString(R.string.fluent_tts_channel),
                NotificationManager.IMPORTANCE_LOW,
            ),
        )
    }
}
