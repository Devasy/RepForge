package com.devasy.repforge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/** Keeps a live desktop pairing reachable while RepForge is in the background. */
class McpPairingService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var promoted = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_DISCONNECT) {
            onDisconnect?.invoke()
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(
                    STATUS_ID, statusNotification(),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                )
            } else {
                startForeground(STATUS_ID, statusNotification())
            }
            promoted = true
            holdLocks()
        } catch (_: RuntimeException) {
            // Android can refuse a foreground service. A failed refresh keeps the running one.
            if (!promoted) {
                onDisconnect?.invoke()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.takeIf { it.isHeld }?.release()
        wifiLock?.takeIf { it.isHeld }?.release()
        showPending(this, 0)
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun holdLocks() {
        if (wakeLock != null) return
        wakeLock = getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "repforge:mcp_pairing")
            ?.apply { acquire(MAX_PAIRING_MILLIS) }
        wifiLock = applicationContext.getSystemService(WifiManager::class.java)
            ?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "repforge:mcp_pairing")
            ?.apply { acquire() }
    }

    private fun statusNotification(): Notification {
        channel(this, STATUS_CHANNEL, "Desktop AI connection", NotificationManager.IMPORTANCE_LOW)
        val disconnect = PendingIntent.getService(
            this, STATUS_ID, Intent(this, McpPairingService::class.java).setAction(ACTION_DISCONNECT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, STATUS_CHANNEL)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Desktop AI pairing is on")
            .setContentText("Your computer can reach RepForge on this Wi-Fi")
            .setContentIntent(openApp(this))
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Disconnect", disconnect).build())
            .build()
    }

    companion object {
        private const val ACTION_DISCONNECT = "com.devasy.repforge.MCP_DISCONNECT"
        private const val STATUS_CHANNEL = "mcp_pairing"
        private const val REVIEW_CHANNEL = "mcp_review"
        private const val STATUS_ID = 9044
        private const val REVIEW_ID = 9045
        private const val MAX_PAIRING_MILLIS = 2 * 60 * 60 * 1000L

        /** Ends the pairing in Dart. The live activity owns this callback. */
        var onDisconnect: (() -> Unit)? = null

        fun start(context: Context): Boolean = try {
            // RepForge is visible here. startForegroundService would crash if stopped before it promotes itself.
            context.startService(Intent(context, McpPairingService::class.java))
            true
        } catch (_: RuntimeException) {
            false
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, McpPairingService::class.java))
        }

        fun showPending(context: Context, count: Int) {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (count <= 0) {
                manager.cancel(REVIEW_ID)
                return
            }
            channel(context, REVIEW_CHANNEL, "Changes to review", NotificationManager.IMPORTANCE_HIGH)
            manager.notify(
                REVIEW_ID,
                Notification.Builder(context, REVIEW_CHANNEL)
                    .setSmallIcon(android.R.drawable.ic_menu_edit)
                    .setContentTitle(if (count == 1) "1 change to review" else "$count changes to review")
                    .setContentText("Nothing is saved until you approve it in RepForge")
                    .setContentIntent(openApp(context))
                    .setAutoCancel(true)
                    .build()
            )
        }

        private fun channel(context: Context, id: String, name: String, importance: Int) {
            context.getSystemService(NotificationManager::class.java)
                ?.createNotificationChannel(NotificationChannel(id, name, importance))
        }

        private fun openApp(context: Context): PendingIntent? =
            context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
                PendingIntent.getActivity(
                    context, STATUS_ID, it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }
    }
}
