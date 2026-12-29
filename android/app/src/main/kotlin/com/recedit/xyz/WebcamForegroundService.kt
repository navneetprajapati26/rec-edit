package com.recedit.xyz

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

/** Keeps the camera going to the laptop with the screen off, and says so in a notification. */
class WebcamForegroundService : Service() {
    companion object {
        private const val CHANNEL_ID = "recedit_webcam"
        private const val NOTIFICATION_ID = 4103
        private const val ACTION_STOP = "com.recedit.xyz.STOP_WEBCAM"
        private const val EXTRA_LAPTOP = "laptop"

        /** Android closes the app if a started service is stopped before its notification shows. */
        private var wanted = false
        private var shown = false

        var onStopRequested: (() -> Unit)? = null

        fun start(context: Context, laptop: String) {
            wanted = true
            context.startForegroundService(
                Intent(context, WebcamForegroundService::class.java).putExtra(EXTRA_LAPTOP, laptop),
            )
        }

        fun stop(context: Context) {
            wanted = false
            if (shown) context.stopService(Intent(context, WebcamForegroundService::class.java))
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            onStopRequested?.invoke()
            stopSelf()
            return START_NOT_STICKY
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Phone as webcam", NotificationManager.IMPORTANCE_LOW),
        )
        val immutable = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(
            this, 2, Intent(this, MainActivity::class.java).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), immutable,
        )
        val stop = PendingIntent.getService(
            this, 3, Intent(this, WebcamForegroundService::class.java).setAction(ACTION_STOP), immutable,
        )
        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Your camera is on")
            .setContentText("Sending to ${intent?.getStringExtra(EXTRA_LAPTOP) ?: "your laptop"}")
            .setSmallIcon(R.drawable.ic_recording)
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        shown = true
        if (!wanted) stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        shown = false
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
