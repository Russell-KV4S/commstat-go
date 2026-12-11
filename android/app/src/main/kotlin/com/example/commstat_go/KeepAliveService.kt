package com.example.commstat_go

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
import android.net.wifi.WifiManager
import android.os.PowerManager

/**
 * Keeps the app process running while it is in the background so the JS8Call
 * connection, log following, backbone sync, and alerts continue. The Flutter
 * engine still belongs to the activity: swiping the app away from recent apps
 * ends it.
 */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            // Exit ends this run only; the saved setting is kept for next launch.
            stopSelf()
            Handler(Looper.getMainLooper()).post { onExitRequested?.invoke() }
            return START_NOT_STICKY
        }
        startForegroundNow()
        holdLocks()
        return START_NOT_STICKY
    }

    private fun startForegroundNow() {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Background operation", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_IMMUTABLE
        )
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, KeepAliveService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_field_alert)
            .setContentTitle("CommStat Go is running")
            .setContentText("Staying connected to JS8Call and your logs.")
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Exit", stop).build())
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /**
     * Without these the phone sleeps its processor and Wi-Fi radio when the
     * screen is off, so the app's timers and socket run late and alerts arrive
     * in a bunch when the phone wakes. They are held only while background
     * operation is on and released when the service stops.
     */
    @Suppress("DEPRECATION")
    private fun holdLocks() {
        if (cpuLock?.isHeld != true) {
            cpuLock = getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "CommStatGo:keepalive")
                ?.apply { setReferenceCounted(false); acquire() }
        }
        if (wifiLock?.isHeld != true) {
            wifiLock = applicationContext.getSystemService(WifiManager::class.java)
                ?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "CommStatGo:wifi")
                ?.apply { setReferenceCounted(false); acquire() }
        }
    }

    private fun releaseLocks() {
        cpuLock?.takeIf { it.isHeld }?.release()
        wifiLock?.takeIf { it.isHeld }?.release()
        cpuLock = null
        wifiLock = null
    }

    private var cpuLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onDestroy() {
        releaseLocks()
        releasePulseLock()
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP = "com.commstatgo.STOP_KEEP_ALIVE"
        private const val CHANNEL = "background"
        private const val NOTIFICATION_ID = 7001

        @Volatile
        var onExitRequested: (() -> Unit)? = null

        @Volatile
        private var pulseLock: PowerManager.WakeLock? = null

        fun pulseWakeLock(context: Context, durationMs: Long = 5_000L) {
            if (!BackgroundPreference.get(context)) return
            val lock = pulseLock ?: synchronized(this) {
                pulseLock ?: context.applicationContext
                    .getSystemService(PowerManager::class.java)
                    ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "CommStatGo:work")
                    ?.apply { setReferenceCounted(false) }
                    ?.also { pulseLock = it }
            }
            lock?.acquire(durationMs.coerceIn(1_000L, 15_000L))
        }

        fun releasePulseLock() {
            synchronized(this) {
                pulseLock?.takeIf { it.isHeld }?.release()
                pulseLock = null
            }
        }
    }
}

object BackgroundPreference {
    private const val FILE = "commstat_background"
    private const val KEY = "enabled"

    fun get(context: Context): Boolean =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getBoolean(KEY, false)

    fun set(context: Context, value: Boolean) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putBoolean(KEY, value).apply()
    }
}
