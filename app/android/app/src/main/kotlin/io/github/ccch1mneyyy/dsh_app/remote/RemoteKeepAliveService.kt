package io.github.ccch1mneyyy.dsh_app.remote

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
import androidx.core.app.NotificationCompat
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R

/**
 * Keeps the relay connection alive while the app is in the background.
 *
 * `DshService` protects the local engine only; a phone driving remote hosts runs
 * no local engine, so nothing held its process up and Android was free to freeze
 * or kill it a few seconds after the app left the foreground. The relay socket
 * then died silently and the desktop's device list showed the phone as offline.
 *
 * The service owns no connection itself — the Dart isolate does. All it does is
 * (a) keep the process in the foreground service state so the socket is not
 * frozen, and (b) hold a partial wake lock so the CPU does not sleep mid-write.
 * It stops as soon as no remote host is in use, so the notification never
 * lingers for someone who turned remote access off.
 */
class RemoteKeepAliveService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
        }
        running = true
        foreground(buildNotification())
        acquireWakeLock()
        // Not sticky: a killed process comes back through the Dart side, which
        // knows whether a remote host is actually still in use.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    private fun acquireWakeLock() {
        if (wakeLock != null) return
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun foreground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                getString(R.string.remote_keepalive_channel),
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = getString(R.string.remote_keepalive_channel_description)
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_upload_done)
            .setContentTitle(getString(R.string.remote_keepalive_title))
            .setContentText(getString(R.string.remote_keepalive_text))
            .setContentIntent(open)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setShowWhen(false)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "dsh_remote_keepalive"
        private const val NOTIFICATION_ID = 0x4453_52
        private const val WAKE_LOCK_TAG = "dsh:remote-keepalive"
        const val ACTION_START = "io.github.ccch1mneyyy.dsh_app.remote.KEEPALIVE_START"
        const val ACTION_STOP = "io.github.ccch1mneyyy.dsh_app.remote.KEEPALIVE_STOP"

        /** True while the foreground service holds the process up. */
        @Volatile
        var running: Boolean = false
            private set

        fun start(context: Context) {
            if (running) return
            val intent = Intent(context, RemoteKeepAliveService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            if (!running) return
            runCatching {
                context.startService(
                    Intent(context, RemoteKeepAliveService::class.java).setAction(ACTION_STOP),
                )
            }
        }
    }
}
