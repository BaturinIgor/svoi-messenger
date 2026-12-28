package com.baturinigor.svoi

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        Phone.engine(this)
        super.onCreate(savedInstanceState)
        Phone.shown(this)
        // Переписка не видна в списке открытых приложений. До Android 13 это
        // возможно только вместе с запретом снимков экрана.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        if (savedInstanceState == null) read(intent)
    }

    /// Приложение одно и живёт дольше экрана: его держит служба связи. Взятое
    /// по имени Flutter не уничтожает вместе с экраном.
    override fun getCachedEngineId(): String = Phone.ENGINE

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        read(intent)
    }

    private fun read(intent: Intent) {
        intent.getStringExtra(Phone.OPEN)?.let { Phone.send("open", mapOf("room" to it)) }
        val answer = intent.getStringExtra(Phone.ANSWER)
        val call = answer ?: intent.getStringExtra(Phone.CALL) ?: return
        // Старое уведомление не должно открывать приложение поверх блокировки.
        if (Phone.ringing != call) return
        if (!Phone.isTest(call)) overLock(true)
        if (answer != null) Phone.send("answer", mapOf("id" to answer))
    }

    /// Вызов виден и на заблокированном телефоне, но только пока он идёт.
    fun overLock(on: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(on)
            setTurnScreenOn(on)
            return
        }
        @Suppress("DEPRECATION")
        val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
        if (on) window.addFlags(flags) else window.clearFlags(flags)
    }
}
