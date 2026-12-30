package com.adilhanney.saber.atlas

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
import android.util.Log
import com.adilhanney.saber.MainActivity
import com.adilhanney.saber.R

/**
 * Says in a notification that the teacher is working, for as long as they are, see stay_awake.dart.
 *
 * Android freezes an app some seconds after another one is in front of it, and the programs it
 * started with it, unless it shows that it's busy.
 */
class WorkService : Service() {
    companion object {
        private const val TITLE = "titre"
        private const val CHANNEL = "prof"
        private const val ID = 7301

        /** Shows [title], or stops when it's null. */
        fun say(context: Context, title: String?) {
            val service = Intent(context, WorkService::class.java)
            if (title == null) {
                context.stopService(service)
                return
            }
            try {
                // the app is in front when it begins to work: it may start this as any other
                context.startService(service.putExtra(TITLE, title))
            } catch (e: IllegalStateException) {
                Log.w("Ardoise", "Not kept awake", e)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(TITLE)
        if (title == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val notification = notification(title)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(ID, notification)
            }
        } catch (e: IllegalStateException) {
            // six hours a day at most, and never from behind
            Log.w("Ardoise", "Not kept awake", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    /** The user closed the app: nothing goes on without it. */
    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()

    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    private fun notification(title: String): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Quand le prof travaille", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        return builder
            .setSmallIcon(R.drawable.ic_rappel)
            .setContentTitle(title)
            .setContentText("Touche pour revenir dans Ardoise")
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setOngoing(true)
            .build()
    }
}
