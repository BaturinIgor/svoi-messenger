package com.baturinigor.svoi

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/// Держит приложение на связи, когда его экран закрыт: иначе о сообщении и
/// вызове узнать неоткуда.
class OnlineService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    /// Телефон во сне перешёл с Wi-Fi на мобильную сеть или обратно. Процессору
    /// нужно несколько секунд бодрствования, чтобы приложение заново связалось
    /// с сервером: иначе связь молчит, пока не включат экран.
    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            try {
                getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "svoi:network")
                    .acquire(20_000)
            } catch (e: Exception) {
                // Без этого связь вернётся позже, при включении экрана.
            }
        }
    }
    private var watching = false

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        try {
            getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(network)
            watching = true
        } catch (e: Exception) {
            // Система не дала следить за сетью: работаем как раньше.
        }
    }

    override fun onDestroy() {
        if (watching) {
            try {
                getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(network)
            } catch (e: Exception) {
                // Уже снято.
            }
            watching = false
        }
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val kind = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            } else {
                0
            }
            ServiceCompat.startForeground(this, ID, notice(), kind)
        } catch (e: Exception) {
            // Система не разрешила работать в фоне: уведомления придут, когда
            // приложение откроют.
            stopSelf()
            return START_NOT_STICKY
        }
        Phone.engine(this)
        if (intent?.action == DECLINE) {
            Phone.send("end", mapOf("id" to intent.getStringExtra(Phone.CALL)))
        }
        return START_STICKY
    }

    private fun notice() = NotificationCompat.Builder(this, CHANNEL.also { channel() })
        .setSmallIcon(R.drawable.ic_notice)
        .setContentTitle("Свои на связи")
        .setContentText("Ждём сообщения и звонки")
        .setPriority(NotificationCompat.PRIORITY_MIN)
        .setShowWhen(false)
        .setOngoing(true)
        .setContentIntent(
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE,
            ),
        )
        .build()

    private fun channel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Связь с сервером", NotificationManager.IMPORTANCE_MIN),
        )
    }

    companion object {
        const val DECLINE = "decline"
        private const val ID = 9
        private const val CHANNEL = "online"

        fun settings(context: Context): SharedPreferences =
            context.getSharedPreferences("phone", Context.MODE_PRIVATE)

        fun enable(context: Context, on: Boolean) {
            settings(context).edit().putBoolean("on", on).apply()
            if (on) start(context) else context.stopService(Intent(context, OnlineService::class.java))
        }

        fun start(context: Context) {
            try {
                ContextCompat.startForegroundService(context, Intent(context, OnlineService::class.java))
            } catch (e: Exception) {
                // Из фона система может не разрешить, тогда при следующем открытии.
            }
        }
    }
}

/// После перезагрузки телефона и обновления приложения связь возвращается сама.
class StartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val known = intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        if (known && OnlineService.settings(context).getBoolean("on", false)) OnlineService.start(context)
    }
}
