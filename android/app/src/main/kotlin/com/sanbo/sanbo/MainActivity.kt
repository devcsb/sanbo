package com.sanbo.sanbo

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.health.connect.client.HealthConnectClient
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

internal const val notificationKindExtra = "sanbo_notification_kind"
internal const val notificationSessionIdExtra = "sanbo_notification_session_id"
private const val healthConnectChannelName = "sanbo/health_connect"

internal enum class HealthConnectIntentKind { MANAGE_DATA, SETTINGS_ACTION }

internal fun healthConnectIntentKind(
    sdkAvailable: Boolean,
    manageIntentResolvable: Boolean,
): HealthConnectIntentKind? = when {
    !sdkAvailable -> null
    manageIntentResolvable -> HealthConnectIntentKind.MANAGE_DATA
    else -> HealthConnectIntentKind.SETTINGS_ACTION
}

internal fun shouldReportSettingsOpened(
    sdkAvailable: Boolean,
    intentStarted: Boolean,
): Boolean = sdkAvailable && intentStarted

internal fun healthConnectSettingsAction(
    sdkAction: String?,
    isAndroid14OrLater: Boolean,
): String = sdkAction?.trim()?.takeIf { it.isNotEmpty() }
    ?: if (isAndroid14OrLater) {
        "android.health.connect.action.HEALTH_HOME_SETTINGS"
    } else {
        "androidx.health.ACTION_HEALTH_CONNECT_SETTINGS"
    }

internal fun notificationKind(kind: String?): String? = kind?.takeIf { it == "highSpeed" }

internal fun notificationKind(intent: Intent?): String? =
    notificationKind(intent?.getStringExtra(notificationKindExtra))

internal fun notificationSessionId(sessionId: String?): String? =
    sessionId?.takeIf { it.isNotEmpty() }

internal fun notificationSessionId(intent: Intent?): String? =
    notificationSessionId(intent?.getStringExtra(notificationSessionIdExtra))

internal fun shouldDeliverNotificationTap(
    channelReady: Boolean,
    hasChannel: Boolean,
): Boolean = channelReady && hasChannel

internal fun shouldAcceptNotificationReadinessAck(
    currentGeneration: Int,
    ackGeneration: Int,
): Boolean = currentGeneration == ackGeneration

class MainActivity : FlutterFragmentActivity() {
    private val methodChannelName = "sanbo/session_notifications"
    private val notificationChannelId = "sanbo_session_alerts"
    private var notificationMethodChannel: MethodChannel? = null
    private var notificationChannelReady = false
    private var notificationChannelGeneration = 0
    private var pendingKind: String? = null
    private var pendingSessionId: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var backupExportHandler: BackupExportHandler? = null
    private var backupImportHandler: BackupImportHandler? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (backupExportHandler?.onActivityResult(requestCode, resultCode, data) == true) return
        if (backupImportHandler?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        backupExportHandler?.close()
        backupExportHandler = null
        backupImportHandler?.close()
        backupImportHandler = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Only the debug application supplies an additional platform view.
        (application as? FlutterPlugin)?.let { flutterEngine.plugins.add(it) }
        backupExportHandler?.close()
        backupExportHandler = BackupExportHandler(this).also {
            it.attach(flutterEngine.dartExecutor.binaryMessenger)
        }
        backupImportHandler?.close()
        backupImportHandler = BackupImportHandler(this).also { it.attach(flutterEngine.dartExecutor.binaryMessenger) }
        createNotificationChannel()

        // A configuration change can create a new Dart messenger. Never reuse
        // the previous engine's readiness acknowledgement for this channel.
        notificationChannelReady = false
        val channelGeneration = ++notificationChannelGeneration
        notificationMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            methodChannelName,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        if (shouldAcceptNotificationReadinessAck(
                                currentGeneration = notificationChannelGeneration,
                                ackGeneration = channelGeneration,
                            )
                        ) {
                            notificationChannelReady = true
                            flushPendingTap()
                        }
                        result.success(null)
                    }
                    "getTimezone" -> result.success(java.util.TimeZone.getDefault().id)
                    "requestPermission" -> requestNotificationPermission(result)
                    "show" -> {
                        val id = call.argument<Int>("id")
                        val title = call.argument<String>("title")
                        val body = call.argument<String>("body")
                        val kind = call.argument<String>("kind")
                        val sessionId = call.argument<String>("sessionId")
                        if (id == null ||
                            !isSupportedNotification(id, kind, sessionId) ||
                            title == null ||
                            body == null
                        ) {
                            result.error("invalid_arguments", "Notification fields are missing or invalid.", null)
                            return@setMethodCallHandler
                        }
                        showNotification(id, title, body, kind, sessionId)
                        result.success(null)
                    }

                    "cancel" -> {
                        call.argument<Int>("id")?.let { id ->
                            try {
                                notificationManager().cancel(id)
                            } catch (_: SecurityException) {
                                // A revoked notification permission must not stop tracking.
                            }
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            healthConnectChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openSettings" -> openHealthConnectSettings(result)
                else -> result.notImplemented()
            }
        }
        deliverOrQueueTap(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deliverOrQueueTap(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != notificationPermissionRequestCode) return
        val result = pendingPermissionResult ?: return
        pendingPermissionResult = null
        result.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
        )
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.success(false)
            return
        }
        pendingPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            notificationPermissionRequestCode,
        )
    }

    private fun openHealthConnectSettings(result: MethodChannel.Result) {
        try {
            val sdkAvailable = HealthConnectClient.getSdkStatus(this) ==
                HealthConnectClient.SDK_AVAILABLE
            if (!sdkAvailable) {
                result.success(false)
                return
            }

            val manageIntent = HealthConnectClient.getHealthConnectManageDataIntent(
                this,
                packageName,
            )
            val manageResolvable = manageIntent.resolveActivity(packageManager) != null
            when (healthConnectIntentKind(sdkAvailable, manageResolvable)) {
                HealthConnectIntentKind.MANAGE_DATA -> {
                    startActivity(manageIntent)
                    result.success(shouldReportSettingsOpened(sdkAvailable, true))
                }
                HealthConnectIntentKind.SETTINGS_ACTION -> {
                    val settingsIntent = Intent(
                        healthConnectSettingsAction(
                            sdkAction = sdkProvidedHealthConnectSettingsAction(),
                            isAndroid14OrLater =
                                Build.VERSION.SDK_INT >=
                                    Build.VERSION_CODES.UPSIDE_DOWN_CAKE,
                        ),
                    )
                    if (settingsIntent.resolveActivity(packageManager) == null) {
                        result.success(false)
                        return
                    }
                    startActivity(settingsIntent)
                    result.success(shouldReportSettingsOpened(sdkAvailable, true))
                }
                null -> result.success(false)
            }
        } catch (_: ActivityNotFoundException) {
            result.success(false)
        } catch (_: SecurityException) {
            result.success(false)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun sdkProvidedHealthConnectSettingsAction(): String? = runCatching {
        // connect-client alpha02 publishes this Kotlin getter as a JVM static
        // method but does not expose it to Kotlin source calls. Keep the SDK
        // action as the source of truth while retaining the documented action
        // fallback for older/provider builds.
        HealthConnectClient::class.java
            .getMethod("getHealthConnectSettingsAction")
            .invoke(null) as? String
    }.getOrNull()

    private fun deliverOrQueueTap(intent: Intent?) {
        val kind = notificationKind(intent) ?: return
        val sessionId = notificationSessionId(intent) ?: return
        val channel = notificationMethodChannel
        if (!shouldDeliverNotificationTap(
                channelReady = notificationChannelReady,
                hasChannel = channel != null,
            )
        ) {
            pendingKind = kind
            pendingSessionId = sessionId
        } else {
            channel?.invokeMethod(
                "notificationTapped",
                mapOf("kind" to kind, "sessionId" to sessionId),
            )
        }
        intent?.removeExtra(notificationKindExtra)
        intent?.removeExtra(notificationSessionIdExtra)
    }

    private fun flushPendingTap() {
        val kind = pendingKind ?: return
        val sessionId = pendingSessionId
        pendingKind = null
        pendingSessionId = null
        notificationMethodChannel?.invokeMethod(
            "notificationTapped",
            mapOf("kind" to kind, "sessionId" to sessionId),
        )
    }

    private fun isSupportedNotification(
        id: Int?,
        kind: String?,
        sessionId: String?,
    ): Boolean = when (id) {
        stationaryWarningId -> kind == "stationary" || kind == "duration"
        highSpeedWarningId -> kind == "highSpeed" && !sessionId.isNullOrEmpty()
        completionNotificationId -> kind == null
        else -> false
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            notificationChannelId,
            "산책 기록 알림",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "장시간 정지와 자동 종료를 알려드려요"
        }
        notificationManager().createNotificationChannel(channel)
    }

    private fun showNotification(
        id: Int,
        title: String,
        body: String,
        kind: String?,
        sessionId: String?,
    ) {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (kind != null) putExtra(notificationKindExtra, kind)
            if (!sessionId.isNullOrEmpty()) {
                putExtra(notificationSessionIdExtra, sessionId)
            }
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            id,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, notificationChannelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_walk)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(Notification.CATEGORY_REMINDER)
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .build()
        try {
            notificationManager().notify(id, notification)
        } catch (_: SecurityException) {
            // Android 13+ users can revoke notifications at any time.
        }
    }

    private fun notificationManager(): NotificationManager {
        return getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    }

    private companion object {
        const val stationaryWarningId = 4101
        const val completionNotificationId = 4102
        const val highSpeedWarningId = 4103
        const val notificationPermissionRequestCode = 4104
    }
}
