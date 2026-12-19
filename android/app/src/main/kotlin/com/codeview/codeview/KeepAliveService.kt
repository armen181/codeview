package com.codeview.codeview

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the app's process (and with it the webview renderer it binds as
 * important) running while a Remote PC terminal is open and the app is in
 * the background. Without a foreground service Android may stop a
 * backgrounded app at any time, which closed the terminal (Dart:
 * lib/platform/keep_alive.dart). Started only from the open app; ends when
 * the last terminal closes or the app is swiped away.
 */
class KeepAliveService : Service() {
    companion object {
        private const val CHANNEL_ID = "codeview_keep_alive"
        private const val NOTIFICATION_ID = 4201
        private const val EXTRA_TEXT = "text"

        fun start(context: Context, text: String) {
            ContextCompat.startForegroundService(
                context,
                Intent(context, KeepAliveService::class.java).putExtra(EXTRA_TEXT, text),
            )
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, KeepAliveService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannel()
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle(intent?.getStringExtra(EXTRA_TEXT) ?: "Terminal open")
            .setContentText("Keeps running while codeview is in the background")
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(open)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Open terminals",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shown while a Remote PC terminal is open, so it keeps " +
                    "running when codeview is in the background"
                setShowBadge(false)
            },
        )
    }
}
