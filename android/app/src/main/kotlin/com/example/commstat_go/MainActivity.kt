
package com.example.commstat_go

import android.Manifest
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import androidx.annotation.RequiresApi
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val directedFile by lazy { DirectedFileAccess(this) }
    private val permissionsRequestCode = 410
    private var permissionReply: MethodChannel.Result? = null
    private var backgroundChannel: MethodChannel? = null
    private val createdChannels = mutableSetOf<String>()
    private val notificationManager get() = getSystemService(NotificationManager::class.java)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commstatgo/directed_log")
            .setMethodCallHandler(directedFile::handle)
        val bgChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commstatgo/background")
        backgroundChannel = bgChannel
        KeepAliveService.onExitRequested = {
            if (!isDestroyed) {
                bgChannel.invokeMethod("stopped", null)
                finishAndRemoveTask()
            }
        }
        bgChannel
            .setMethodCallHandler { call, reply ->
                when (call.method) {
                    "state" -> reply.success(
                        mapOf(
                            "enabled" to BackgroundPreference.get(this),
                            "unrestricted" to getSystemService(PowerManager::class.java)
                                .isIgnoringBatteryOptimizations(packageName),
                        )
                    )
                    "set" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled == null) {
                            reply.error("invalid_request", "Expected true or false.", null)
                        } else {
                            try {
                                val intent = Intent(this, KeepAliveService::class.java)
                                if (enabled) {
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                        startForegroundService(intent)
                                    } else {
                                        startService(intent)
                                    }
                                } else {
                                    stopService(intent)
                                }
                                BackgroundPreference.set(this, enabled)
                                reply.success(null)
                            } catch (error: Exception) {
                                reply.error("service_unavailable", "Android did not allow background operation.", null)
                            }
                        }
                    }
                    "stop" -> {
                        stopService(Intent(this, KeepAliveService::class.java))
                        reply.success(null)
                    }
                    "pulseWakeLock" -> {
                        KeepAliveService.pulseWakeLock(this)
                        reply.success(null)
                    }
                    "recentExits" -> reply.success(recentExits())
                    "batterySettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            reply.success(null)
                        } catch (error: Exception) {
                            reply.error("settings_unavailable", "Battery settings could not be opened.", null)
                        }
                    }
                    else -> reply.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.commstatgo/field_alerts")
            .setMethodCallHandler { call, reply ->
                when (call.method) {
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) {
                            if (permissionReply != null) {
                                reply.error("permission_in_progress", "Notification permission is already being requested.", null)
                            } else {
                                permissionReply = reply
                                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), permissionsRequestCode)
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
                    else -> reply.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionsRequestCode) {
            val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
            permissionReply?.success(granted)
            permissionReply = null
        }
    }

    @Deprecated("Android's activity-result callback is required for the document picker.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        directedFile.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        KeepAliveService.onExitRequested = null
        KeepAliveService.releasePulseLock()
        backgroundChannel = null
        directedFile.close()
        super.onDestroy()
    }

    /** Why Android ended recent runs, to explain late alerts. Newest first. */
    private fun recentExits(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(packageName, 0, 6)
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
        val channelName = when (category) {
            "priority" -> "Priority StatReps"
            "statreps" -> "All StatReps"
            "bulletins" -> "Bulletins"
            "mentions" -> "Callsign mentions"
            else -> return
        }
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openApp = PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            if (createdChannels.add(category)) {
                manager.createNotificationChannel(NotificationChannel(category, channelName, NotificationManager.IMPORTANCE_HIGH))
            }
            Notification.Builder(this, category)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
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
}
