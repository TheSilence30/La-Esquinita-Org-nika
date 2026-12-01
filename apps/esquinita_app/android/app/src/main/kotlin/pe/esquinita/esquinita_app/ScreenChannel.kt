package pe.esquinita.esquinita_app

import android.app.Activity
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * "Mantener pantalla encendida": FLAG_KEEP_SCREEN_ON on this activity's
 * window. Android pauses the app with the screen off, so it stops syncing
 * (2026-12-01). The flag only acts while the app is in the foreground:
 * locking the tablet or leaving the app lets the screen turn off as usual.
 */
class ScreenChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "pe.esquinita/screen")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "keepOn" -> {
                    val on = call.argument<Boolean>("on") ?: false
                    activity.runOnUiThread {
                        if (on) {
                            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }
}
