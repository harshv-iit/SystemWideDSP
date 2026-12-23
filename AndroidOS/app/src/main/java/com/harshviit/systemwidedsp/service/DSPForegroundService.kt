package com.harshviit.systemwidedsp.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import androidx.core.content.ContextCompat
import com.harshviit.systemwidedsp.MainActivity
import com.harshviit.systemwidedsp.R
import com.harshviit.systemwidedsp.audio.DynamicsProcessingEngine

/**
 * Process-wide singleton holder so `MainActivity` destruction or swiping Recents
 * never releases or duplicates the `DynamicsProcessing` instance on session 0.
 */
object DSPRuntimeHolder {
    @Volatile
    private var engineInstance: DynamicsProcessingEngine? = null

    fun getEngine(context: Context): DynamicsProcessingEngine {
        return engineInstance ?: synchronized(this) {
            engineInstance ?: DynamicsProcessingEngine(context.applicationContext).also {
                engineInstance = it
            }
        }
    }

    fun releaseEngine() {
        synchronized(this) {
            engineInstance?.release()
            engineInstance = null
        }
    }
}

/**
 * Lightweight START_STICKY foreground service keeping SystemWideDSP active
 * even when the user swipes the app away from Recents.
 */
class DSPForegroundService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val prefs = getSharedPreferences(DSPQuickTileService.PREFS_NAME, Context.MODE_PRIVATE)
        when (intent?.action) {
            ACTION_STOP -> {
                DSPRuntimeHolder.releaseEngine()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_BYPASS -> {
                val nextBypass = !prefs.getBoolean(DSPQuickTileService.KEY_GLOBAL_BYPASS, false)
                prefs.edit().putBoolean(DSPQuickTileService.KEY_GLOBAL_BYPASS, nextBypass).apply()
            }
        }

        val bypassed = prefs.getBoolean(DSPQuickTileService.KEY_GLOBAL_BYPASS, false)
        startForeground(NOTIFICATION_ID, buildNotification(bypassed))
        // Touch holder so engine stays alive with process.
        DSPRuntimeHolder.getEngine(this)
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Deliberately keep the service & DynamicsProcessing running when swiped from Recents.
        super.onTaskRemoved(rootIntent)
    }

    private fun ensureChannel() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "SystemWideDSP Engine",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps global audio processing active in the background."
                setShowBadge(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(bypassed: Boolean): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
        val openPi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val toggleIntent = Intent(this, DSPForegroundService::class.java).apply {
            action = ACTION_TOGGLE_BYPASS
        }
        val togglePi = PendingIntent.getService(
            this,
            1,
            toggleIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val stopIntent = Intent(this, DSPForegroundService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPi = PendingIntent.getService(
            this,
            2,
            stopIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val statusText = if (bypassed) "Bypassed — tap Resume to re-enable" else "Active on global audio mix"
        val toggleLabel = if (bypassed) "Resume" else "Bypass"

        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("SystemWideDSP")
            .setContentText(statusText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(openPi)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, toggleLabel, togglePi).build())
            .addAction(Notification.Action.Builder(null, "Stop", stopPi).build())
            .build()
    }

    companion object {
        const val CHANNEL_ID = "systemwidedsp_engine"
        const val NOTIFICATION_ID = 1042
        const val ACTION_TOGGLE_BYPASS = "com.harshviit.systemwidedsp.action.TOGGLE_BYPASS"
        const val ACTION_STOP = "com.harshviit.systemwidedsp.action.STOP"

        fun start(context: Context) {
            runCatching {
                val intent = Intent(context.applicationContext, DSPForegroundService::class.java)
                ContextCompat.startForegroundService(context.applicationContext, intent)
            }
        }
    }
}
