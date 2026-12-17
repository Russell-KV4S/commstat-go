package com.example.commstat_go

import android.Manifest
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.RingtoneManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The app's one Flutter engine and its native channels. The process holds it,
 * not the screen, so polling and alerts carry on when Android destroys the
 * screen (or the app is swiped away) while background operation is on.
 */
internal class AppEngine private constructor(private val context: Context) {
    val engine = FlutterEngine(context)

    /** The screen showing the app, or null while it runs without one. */
    var activity: MainActivity? = null

    /** True while the background service should keep the app running. */
    var keepRunning = false
        private set

    val directedFile = DirectedFileAccess(context) { activity }
    private var permissionReply: MethodChannel.Result? = null
    private val notificationManager get() = context.getSystemService(NotificationManager::class.java)
    private val backgroundChannel =
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.commstatgo/background")

    init {
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.commstatgo/directed_log")
            .setMethodCallHandler(directedFile::handle)
        backgroundChannel.setMethodCallHandler(::handleBackground)
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.commstatgo/field_alerts")
            .setMethodCallHandler(::handleAlert)
        KeepAliveService.onExitRequested = ::exit
    }

    private fun handleBackground(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "state" -> reply.success(
                mapOf(
                    "enabled" to BackgroundPreference.get(context),
                    "unrestricted" to context.getSystemService(PowerManager::class.java)
                        .isIgnoringBatteryOptimizations(context.packageName),
                )
            )
            "set" -> {
                val enabled = call.arguments as? Boolean
                if (enabled == null) {
                    reply.error("invalid_request", "Expected true or false.", null)
                } else {
                    try {
                        val intent = Intent(context, KeepAliveService::class.java)
                        if (enabled) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                context.startForegroundService(intent)
                            } else {
                                context.startService(intent)
                            }
                        } else {
                            context.stopService(intent)
                        }
                        keepRunning = enabled
                        BackgroundPreference.set(context, enabled)
                        reply.success(null)
                    } catch (error: Exception) {
                        reply.error("service_unavailable", "Android did not allow background operation.", null)
                    }
                }
            }
            "stop" -> {
                keepRunning = false
                context.stopService(Intent(context, KeepAliveService::class.java))
                reply.success(null)
            }
            "pulseWakeLock" -> {
                KeepAliveService.pulseWakeLock(context)
                reply.success(null)
            }
            "recentExits" -> reply.success(recentExits())
            "batterySettings" -> {
                try {
                    activity!!.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                    reply.success(null)
                } catch (error: Exception) {
                    reply.error("settings_unavailable", "Battery settings could not be opened.", null)
                }
            }
            else -> reply.notImplemented()
        }
    }

    private fun handleAlert(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "requestPermission" -> {
                val screen = activity
                if (Build.VERSION.SDK_INT >= 33 && screen != null &&
                    context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    if (permissionReply != null) {
                        reply.error("permission_in_progress", "Notification permission is already being requested.", null)
                    } else {
                        permissionReply = reply
                        screen.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERMISSIONS_REQUEST)
                    }
                } else {
                    reply.success(notificationManager.areNotificationsEnabled())
                }
            }
            "show" -> {
                val id = call.argument<Int>("id")
                val category = call.argument<String>("category")
                val title = call.argument<String>("title")
                val text = call.argument<String>("body")
                if (id == null || category == null || title == null || text == null) {
                    reply.error("invalid_alert", "The notification is missing required fields.", null)
                } else {
                    showAlert(id, category, title, text)
                    reply.success(null)
                }
            }
            "sounds" -> {
                if (Build.VERSION.SDK_INT < 26) {
                    reply.success(null)
                } else {
                    reply.success(CHANNEL_NAMES.keys.associateWith(::soundName))
                }
            }
            "soundSettings" -> openSoundSettings(call.arguments as? String, reply)
            else -> reply.notImplemented()
        }
    }

    /** A channel keeps the sound the user picked, so creating it again is harmless. */
    @RequiresApi(26)
    private fun ensureChannel(category: String): NotificationChannel {
        notificationManager.getNotificationChannel(category)?.let { return it }
        val channel = NotificationChannel(category, CHANNEL_NAMES[category], NotificationManager.IMPORTANCE_HIGH)
        notificationManager.createNotificationChannel(channel)
        return notificationManager.getNotificationChannel(category) ?: channel
    }

    @RequiresApi(26)
    private fun soundName(category: String): String {
        val channel = ensureChannel(category)
        if (channel.importance == NotificationManager.IMPORTANCE_NONE) return "Turned off"
        val sound = channel.sound
        if (channel.importance < NotificationManager.IMPORTANCE_DEFAULT || sound == null || sound.toString().isEmpty()) {
            return "Silent"
        }
        return try {
            RingtoneManager.getRingtone(context, sound)?.getTitle(context) ?: "Custom sound"
        } catch (_: Exception) {
            "Custom sound"
        }
    }

    private fun openSoundSettings(category: String?, reply: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 26 || category == null || category !in CHANNEL_NAMES) {
            reply.error("settings_unavailable", "Sound settings are not available on this phone.", null)
            return
        }
        try {
            ensureChannel(category)
            activity!!.startActivity(
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, category)
            )
            reply.success(null)
        } catch (error: Exception) {
            reply.error("settings_unavailable", "Sound settings could not be opened.", null)
        }
    }

    fun onPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSIONS_REQUEST) return
        permissionReply?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        permissionReply = null
    }

    /** Exit was tapped on the service notification. */
    private fun exit() {
        keepRunning = false
        val screen = activity
        if (screen != null && !screen.isDestroyed) {
            backgroundChannel.invokeMethod("stopped", null)
            screen.finishAndRemoveTask()
        } else {
            forget()
            engine.destroy()
        }
    }

    /** Drops this engine so the next launch starts a new one. */
    fun forget() {
        if (current !== this) return
        current = null
        KeepAliveService.onExitRequested = null
        KeepAliveService.releasePulseLock()
        directedFile.close()
    }

    /** Why Android ended recent runs, to explain late alerts. Newest first. */
    private fun recentExits(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return context.getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(context.packageName, 0, 6)
            .map(::describeExit)
    }

    @RequiresApi(30)
    private fun describeExit(exit: ApplicationExitInfo): Map<String, Any?> {
        val reason = when (exit.reason) {
            ApplicationExitInfo.REASON_USER_REQUESTED -> "closed by user or system settings"
            ApplicationExitInfo.REASON_USER_STOPPED -> "stopped by user"
            ApplicationExitInfo.REASON_EXIT_SELF -> "app exited"
            ApplicationExitInfo.REASON_LOW_MEMORY -> "phone ran low on memory"
            ApplicationExitInfo.REASON_CRASH -> "app crashed"
            ApplicationExitInfo.REASON_CRASH_NATIVE -> "app crashed (native)"
            ApplicationExitInfo.REASON_ANR -> "app stopped responding"
            ApplicationExitInfo.REASON_SIGNALED -> "killed by Android"
            ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "killed for using too much power or memory"
            ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "a permission changed"
            ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "a system service it used stopped"
            else -> "other (code ${exit.reason})"
        }
        return mapOf("time" to exit.timestamp, "reason" to reason, "detail" to exit.description?.take(80))
    }

    private fun showAlert(id: Int, category: String, title: String, text: String) {
        val manager = notificationManager
        if (!manager.areNotificationsEnabled()) return
        if (category !in CHANNEL_NAMES) return
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openApp = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            ensureChannel(category)
            Notification.Builder(context, category)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_field_alert)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(openApp)
            .setAutoCancel(true)
            .build()
        manager.notify(id, notification)
    }

    companion object {
        private const val PERMISSIONS_REQUEST = 410
        private val CHANNEL_NAMES = mapOf(
            "priority" to "Priority StatReps",
            "statreps" to "All StatReps",
            "bulletins" to "Bulletins",
            "messages" to "Messages",
            "mentions" to "Callsign mentions",
            "news" to "News alert words",
        )
        private var current: AppEngine? = null

        /** Main thread only. */
        fun get(context: Context): AppEngine =
            current ?: AppEngine(context.applicationContext).also { current = it }
    }
}
