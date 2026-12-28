package com.baturinigor.svoi

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.localauth.LocalAuthPlugin
import java.lang.ref.WeakReference
import java.util.concurrent.atomic.AtomicBoolean

/// Уведомления и вызовы без Google: приложение само остаётся на связи с
/// семейным сервером. Экран может быть закрыт, приложение при этом одно.
@SuppressLint("StaticFieldLeak") // Хранится только контекст приложения.
object Phone {
    const val ENGINE = "svoi"
    const val OPEN = "room"
    const val ANSWER = "answer"
    const val CALL = "call"
    private const val MESSAGES = "messages"
    private const val CALLS = "calls"
    private const val RINGING = 8

    private lateinit var context: Context
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var ear: PowerManager.WakeLock? = null
    private var melody: Ringtone? = null
    private var ready = false
    private val waiting = mutableListOf<Pair<String, Map<String, Any?>>>()
    private var screen = WeakReference<MainActivity>(null)

    /// Звонок, который звонит прямо сейчас.
    var ringing: String? = null
        private set

    private val notices get() = context.getSystemService(NotificationManager::class.java)

    fun engine(any: Context): FlutterEngine = engine ?: start(any.applicationContext)

    private fun start(app: Context): FlutterEngine {
        context = app
        channels()
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        val fresh = FlutterEngine(app)
        val messenger = fresh.dartExecutor.binaryMessenger
        Files.listen(app, messenger)
        channel = MethodChannel(messenger, "svoi/phone").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "trouble") {
                    result.success(trouble())
                } else if (call.method == "unstick") {
                    result.success(unstick())
                } else {
                    handle(call)
                    result.success(null)
                }
            }
        }
        MethodChannel(messenger, "svoi/call").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> CallService.start(
                    context,
                    call.argument<String>("id").orEmpty(),
                    call.argument<String>("name").orEmpty(),
                    call.argument<Boolean>("video") ?: false,
                )
                "ear" -> atEar(call.argument<Boolean>("on") ?: false)
                "stop" -> {
                    atEar(false)
                    CallService.stop(context)
                }
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
        fresh.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = fresh
        FlutterEngineCache.getInstance().put(ENGINE, fresh)
        return fresh
    }

    fun shown(activity: MainActivity) {
        screen = WeakReference(activity)
    }

    fun send(method: String, args: Map<String, Any?>) {
        if (ready) channel?.invokeMethod(method, args) else waiting += method to args
    }

    private fun handle(call: MethodCall) {
        val id = call.argument<String>("id").orEmpty()
        when (call.method) {
            "ready" -> {
                ready = true
                val queue = waiting.toList()
                waiting.clear()
                queue.forEach { (method, args) -> channel?.invokeMethod(method, args) }
            }
            "settle" -> {
                OnlineService.enable(context, true)
                ask()
            }
            "leave" -> {
                OnlineService.enable(context, false)
                notices.cancelAll()
            }
            "message" -> message(
                call.argument<String>("room").orEmpty(),
                call.argument<String>("title").orEmpty(),
                call.argument<String>("text").orEmpty(),
            )
            "clear" -> notices.cancel(call.argument<String>("room"), 0)
            "incoming" -> incoming(
                id,
                call.argument<String>("name").orEmpty(),
                call.argument<Boolean>("video") ?: false,
                call.argument<Boolean>("ring") ?: true,
            )
            "fix" -> fix()
            "answered" -> hush(id)
            // Свой звонок тоже остаётся поверх блокировки: иначе после
            // «Перезвонить» с заблокированного экрана вместо разговора виден
            // экран с кодом.
            "outgoing" -> screen.get()?.overLock(true)
            "minimized" -> screen.get()?.overLock(false)
            "ended" -> {
                hush(id)
                if (call.argument<Boolean>("talking") != true) screen.get()?.overLock(false)
            }
        }
    }

    private fun hush(id: String) {
        if (ringing != id) return
        melody?.stop()
        melody = null
        vibrator().cancel()
        ringing = null
        notices.cancel(RINGING)
    }

    private fun vibrator(): Vibrator =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Vibrator::class.java)
        }

    /// Звонит как обычный телефон: его мелодией, его громкостью и с учётом
    /// режима без звука.
    private fun ring() {
        val mode = context.getSystemService(AudioManager::class.java).ringerMode
        val voice = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        if (mode == AudioManager.RINGER_MODE_NORMAL) {
            melody?.stop()
            melody = RingtoneManager.getRingtone(
                context,
                RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_RINGTONE)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
            )?.apply {
                audioAttributes = voice
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLooping = true
                play()
            }
        }
        if (mode == AudioManager.RINGER_MODE_SILENT) return
        val pattern = longArrayOf(0, 900, 900)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator().vibrate(VibrationEffect.createWaveform(pattern, 0), voice)
        } else {
            @Suppress("DEPRECATION")
            vibrator().vibrate(pattern, 0, voice)
        }
    }

    /// Разрешение на уведомления и на работу в спящем режиме. Второе система
    /// предлагает один раз: без него вызов может опоздать.
    private fun ask() {
        val activity = screen.get() ?: return
        // Без доступа к Bluetooth звонок не уйдёт в беспроводные наушники,
        // слуховой аппарат или машину. Оба вопроса система задаёт подряд.
        val wanted = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) add(Manifest.permission.POST_NOTIFICATIONS)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(Manifest.permission.BLUETOOTH_CONNECT)
        }.filter { ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED }
        if (wanted.isNotEmpty()) activity.requestPermissions(wanted.toTypedArray(), 1)
        val asked = OnlineService.settings(context)
        val power = context.getSystemService(PowerManager::class.java)
        if (asked.getBoolean("asked", false) || power.isIgnoringBatteryOptimizations(context.packageName)) return
        asked.edit().putBoolean("asked", true).apply()
        try {
            @SuppressLint("BatteryLife")
            val request = Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:${context.packageName}"),
            )
            activity.startActivity(request)
        } catch (e: Exception) {
            // На некоторых телефонах такого экрана нет.
        }
    }

    /// Запрос отпечатка, прерванный вместе с экраном, плагин считает
    /// незаконченным и больше не спрашивает, пока жив процесс. А процесс держит
    /// служба связи. Снимаем эту пометку сами; поле ищем по типу, имя могло
    /// смениться при сборке.
    private fun unstick(): Boolean = try {
        val plugin = engine?.plugins?.get(LocalAuthPlugin::class.java)
        val flag = plugin?.javaClass?.declaredFields?.firstOrNull { it.type == AtomicBoolean::class.java }
        if (plugin == null || flag == null) {
            false
        } else {
            flag.isAccessible = true
            (flag.get(plugin) as AtomicBoolean).set(false)
            true
        }
    } catch (e: Exception) {
        false
    }

    /// Что мешает узнать о сообщении или звонке. null, если всё разрешено.
    private fun trouble(): String? {
        val power = context.getSystemService(PowerManager::class.java)
        return when {
            !NotificationManagerCompat.from(context).areNotificationsEnabled() || blocked(MESSAGES) || blocked(CALLS) -> "off"
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && !notices.canUseFullScreenIntent() -> "screen"
            !power.isIgnoringBatteryOptimizations(context.packageName) -> "battery"
            else -> null
        }
    }

    private fun blocked(channel: String) =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            notices.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE

    /// Открывает ту страницу настроек, где это исправляется.
    @SuppressLint("BatteryLife")
    private fun fix() {
        val app = Uri.parse("package:${context.packageName}")
        val page = when (trouble()) {
            "screen" -> Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, app)
            "battery" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, app)
            else -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
            }
        }
        for (target in listOf(page, Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app))) {
            try {
                context.startActivity(target.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (e: Exception) {
                // Такой страницы на этом телефоне нет, открываем общую.
            }
        }
    }

    private fun channels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        notices.createNotificationChannel(
            NotificationChannel(MESSAGES, "Сообщения", NotificationManager.IMPORTANCE_HIGH),
        )
        notices.createNotificationChannel(
            NotificationChannel(CALLS, "Входящие звонки", NotificationManager.IMPORTANCE_HIGH).apply {
                // Мелодию и вибрацию включает само приложение.
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },
        )
    }

    private fun screenWith(key: String, value: String): PendingIntent = PendingIntent.getActivity(
        context,
        (key + value).hashCode(),
        Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(key, value),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun message(room: String, title: String, text: String) {
        notices.notify(
            room,
            0,
            NotificationCompat.Builder(context, MESSAGES)
                .setSmallIcon(R.drawable.ic_notice)
                .setContentTitle(title)
                .setContentText(text)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setAutoCancel(true)
                .setContentIntent(screenWith(OPEN, room))
                .build(),
        )
    }

    /// Пробный звонок из настроек: разговора за ним нет, поэтому поверх
    /// блокировки приложение не открываем, хватит уведомления с кнопками.
    fun isTest(id: String) = id.startsWith("test-")

    private fun incoming(id: String, name: String, video: Boolean, loud: Boolean) {
        ringing = id
        // Экран приложения мог остаться открытым под блокировкой.
        if (!isTest(id)) screen.get()?.overLock(true)
        if (loud) ring()
        val decline = PendingIntent.getService(
            context,
            id.hashCode(),
            Intent(context, OnlineService::class.java).setAction(OnlineService.DECLINE).putExtra(CALL, id),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = screenWith(CALL, id)
        val caller = Person.Builder().setName(name.ifEmpty { "Свои" }).setImportant(true).build()
        notices.notify(
            RINGING,
            NotificationCompat.Builder(context, CALLS)
                .setSmallIcon(R.drawable.ic_notice)
                .setContentTitle(name)
                .setContentText(if (video) "Видеозвонок" else "Звонок")
                .setStyle(NotificationCompat.CallStyle.forIncomingCall(caller, decline, screenWith(ANSWER, id)))
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setContentIntent(open)
                .setFullScreenIntent(open, true)
                .build(),
        )
    }

    // Датчик приближения гасит экран у уха: щека не нажмёт на кнопки.
    private fun atEar(on: Boolean) {
        if (!on) {
            ear?.let { if (it.isHeld) it.release() }
            ear = null
            return
        }
        if (ear != null) return
        val power = context.getSystemService(PowerManager::class.java)
        if (!power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
        ear = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "svoi:call").apply { acquire(3 * 60 * 60 * 1000L) }
    }
}
