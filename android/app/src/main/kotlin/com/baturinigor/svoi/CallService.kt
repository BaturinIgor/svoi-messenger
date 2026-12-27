package com.baturinigor.svoi

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/// Пока идёт разговор, система не отключает микрофон и камеру, даже если экран
/// погас или человек открыл другое приложение.
class CallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == END) {
            // Решает приложение: оно попрощается с собеседником и остановит службу.
            Phone.send("end", mapOf("id" to intent.getStringExtra(Phone.CALL)))
            return START_NOT_STICKY
        }
        val name = intent?.getStringExtra(NAME).orEmpty()
        val id = intent?.getStringExtra(Phone.CALL).orEmpty()
        val video = intent?.getBooleanExtra(VIDEO, false) ?: false
        try {
            ServiceCompat.startForeground(this, ID, notice(name, id), kind(video))
        } catch (e: Exception) {
            // Без разрешения на микрофон служба не нужна: говорить всё равно нечем.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun kind(video: Boolean): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return 0
        val camera = video && granted(Manifest.permission.CAMERA)
        return ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
            (if (camera) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0)
    }

    private fun granted(permission: String) =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    private fun notice(name: String, id: String): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL, "Идёт разговор", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val end = PendingIntent.getService(
            this,
            id.hashCode(),
            Intent(this, CallService::class.java).setAction(END).putExtra(Phone.CALL, id),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, CHANNEL)
            .addAction(0, "Завершить", end)
            .setSmallIcon(android.R.drawable.stat_sys_phone_call)
            .setContentTitle(name)
            .setContentText("Идёт разговор. Нажмите, чтобы вернуться")
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val ID = 7
        private const val CHANNEL = "call"
        private const val NAME = "name"
        private const val END = "end"
        private const val VIDEO = "video"

        fun start(context: Context, id: String, name: String, video: Boolean) {
            val intent = Intent(context, CallService::class.java)
                .putExtra(Phone.CALL, id)
                .putExtra(NAME, name)
                .putExtra(VIDEO, video)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CallService::class.java))
        }
    }
}
