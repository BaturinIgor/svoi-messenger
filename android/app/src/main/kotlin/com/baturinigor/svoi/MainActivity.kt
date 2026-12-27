package com.baturinigor.svoi

import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var ear: PowerManager.WakeLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Переписка не видна в списке открытых приложений. До Android 13 это
        // возможно только вместе с запретом снимков экрана.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "svoi/call").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    CallService.start(this, call.argument<String>("name").orEmpty(), call.argument<Boolean>("video") ?: false)
                    result.success(null)
                }
                "ear" -> {
                    atEar(call.argument<Boolean>("on") ?: false)
                    result.success(null)
                }
                "stop" -> {
                    atEar(false)
                    CallService.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    // Датчик приближения гасит экран у уха: щека не нажмёт на кнопки.
    private fun atEar(on: Boolean) {
        if (!on) {
            ear?.let { if (it.isHeld) it.release() }
            ear = null
            return
        }
        if (ear != null) return
        val power = getSystemService(PowerManager::class.java)
        if (!power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
        ear = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "svoi:call").apply { acquire(3 * 60 * 60 * 1000L) }
    }

    override fun onDestroy() {
        atEar(false)
        super.onDestroy()
    }
}
