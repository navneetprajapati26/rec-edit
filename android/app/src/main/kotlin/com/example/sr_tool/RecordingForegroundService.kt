package com.example.sr_tool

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

/**
 * Keeps screen, camera and microphone recording alive while the user switches apps.
 * Displays a persistent ongoing notification with a Stop Recording action.
 */
class RecordingForegroundService : Service() {
    companion object {
        const val CHANNEL_ID = "framecast_recording"
        const val NOTIFICATION_ID = 4102
        const val ACTION_START = "com.example.sr_tool.START_RECORDING"
        const val ACTION_STOP = "com.example.sr_tool.STOP_RECORDING"
        const val ACTION_UPDATE = "com.example.sr_tool.UPDATE_DURATION"
        const val EXTRA_DURATION_MS = "durationMs"
        const val EXTRA_HAS_PROJECTION = "hasProjection"
        const val EXTRA_HAS_CAMERA = "hasCamera"
        const val EXTRA_HAS_MIC = "hasMic"

        var onStopRequested: (() -> Unit)? = null
        var onServiceStarted: (() -> Unit)? = null

        fun start(
            context: Context,
            hasProjection: Boolean,
            hasCamera: Boolean,
            hasMic: Boolean,
        ) {
            val intent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_HAS_PROJECTION, hasProjection)
                putExtra(EXTRA_HAS_CAMERA, hasCamera)
                putExtra(EXTRA_HAS_MIC, hasMic)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun updateDuration(context: Context, durationMs: Long) {
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            mgr.notify(NOTIFICATION_ID, buildNotification(context, durationMs))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, RecordingForegroundService::class.java))
        }

        private fun buildNotification(context: Context, durationMs: Long): Notification {
            val secs = durationMs / 1000
            val formatted = String.format("%02d:%02d:%02d", secs / 3600, (secs / 60) % 60, secs % 60)
            val stopIntent = Intent(context, RecordingForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            val stopPending = PendingIntent.getService(
                context,
                1,
                stopIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                0,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            return builder
                .setContentTitle("FrameCast is recording")
                .setContentText("Elapsed · $formatted")
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setOngoing(true)
                .setContentIntent(openPending)
                .addAction(
                    Notification.Action.Builder(
                        null,
                        "Stop",
                        stopPending,
                    ).build()
                )
                .build()
        }
    }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "FrameCast Recording",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Active screen, camera and microphone recording indicator"
            }
            val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            mgr.createNotificationChannel(channel)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                onStopRequested?.invoke()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                val notification = buildNotification(this, 0L)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    var type = 0
                    if (intent.getBooleanExtra(EXTRA_HAS_PROJECTION, true)) {
                        type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        if (intent.getBooleanExtra(EXTRA_HAS_CAMERA, false)) {
                            type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                        }
                        if (intent.getBooleanExtra(EXTRA_HAS_MIC, false)) {
                            type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                        }
                    }
                    startForeground(NOTIFICATION_ID, notification, type)
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                onServiceStarted?.invoke()
            }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
