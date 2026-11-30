package cl.partner.fiscalizacion.waze_fiscalizacion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "cl.partner.fiscalizacion/app_lifecycle"
        private const val BACKGROUND_TIMEOUT_MS = 10 * 60 * 1000L // 10 minutos reales fuera de primer plano
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var isInForeground = false
    private var stoppedAtRealtimeMs: Long = 0L
    private var receiverRegistered = false

    private val backgroundExitRunnable = Runnable {
        if (!isInForeground) {
            closeAppCompletely()
        }
    }

    // Si el teléfono estuvo con pantalla apagada (deep sleep), Handler.postDelayed pausa su reloj;
    // al encenderse la pantalla comprobamos el tiempo real transcurrido (elapsedRealtime).
    private val wakeCheckReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (!isInForeground && stoppedAtRealtimeMs > 0L) {
                val elapsed = SystemClock.elapsedRealtime() - stoppedAtRealtimeMs
                if (elapsed >= BACKGROUND_TIMEOUT_MS) {
                    closeAppCompletely()
                } else {
                    mainHandler.removeCallbacks(backgroundExitRunnable)
                    mainHandler.postDelayed(backgroundExitRunnable, BACKGROUND_TIMEOUT_MS - elapsed)
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(wakeCheckReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(wakeCheckReceiver, filter)
        }
        receiverRegistered = true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "closeApp") {
                    result.success(true)
                    mainHandler.post { closeAppCompletely() }
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onStart() {
        super.onStart()
        isInForeground = true
        stoppedAtRealtimeMs = 0L
        mainHandler.removeCallbacks(backgroundExitRunnable)
    }

    override fun onStop() {
        super.onStop()
        isInForeground = false
        mainHandler.removeCallbacks(backgroundExitRunnable)
        if (!isChangingConfigurations) {
            stoppedAtRealtimeMs = SystemClock.elapsedRealtime()
            mainHandler.postDelayed(backgroundExitRunnable, BACKGROUND_TIMEOUT_MS)
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(backgroundExitRunnable)
        if (receiverRegistered) {
            try {
                unregisterReceiver(wakeCheckReceiver)
            } catch (_: Exception) {}
            receiverRegistered = false
        }
        super.onDestroy()
    }

    private fun closeAppCompletely() {
        mainHandler.removeCallbacks(backgroundExitRunnable)
        if (receiverRegistered) {
            try {
                unregisterReceiver(wakeCheckReceiver)
            } catch (_: Exception) {}
            receiverRegistered = false
        }
        finishAndRemoveTask()
        mainHandler.postDelayed({ exitProcess(0) }, 150L)
    }
}
