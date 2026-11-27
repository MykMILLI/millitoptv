package com.example.millitop_tv

import android.util.Log
import android.os.SystemClock
import android.view.KeyEvent

import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {

    private val tvInputTraceDevice: Boolean by lazy { televisionDevice() }
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val navigationKey = event.keyCode in setOf(
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_MENU
        )
        if (!navigationKey || event.repeatCount > 0 || !tvInputTraceDevice) {
            return super.dispatchKeyEvent(event)
        }
        val started = SystemClock.elapsedRealtime()
        Log.i("MillitopTvInput", "begin action=${event.action} keyCode=${event.keyCode}")
        try {
            return super.dispatchKeyEvent(event)
        } finally {
            Log.i("MillitopTvInput", "end action=${event.action} keyCode=${event.keyCode} elapsedMs=${SystemClock.elapsedRealtime() - started}")
        }
    }

    private fun televisionDevice(): Boolean {
        val mode = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        return mode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "millitop/android_tv")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capabilities" -> result.success(mapOf(
                        "isTv" to televisionDevice(),
                        "sdkInt" to Build.VERSION.SDK_INT,
                        "abis" to Build.SUPPORTED_ABIS.toList(),
                        "model" to Build.MODEL,
                        "manufacturer" to Build.MANUFACTURER
                    ))
                    "launchEmby" -> {
                        if (!televisionDevice()) {
                            result.error("TV_ONLY", "Native Emby routing is enabled only on Android TV.", null)
                        } else {
                            val candidates = listOf("tv.emby.embyatv", "com.mb.android")
                            var launch: Intent? = null
                            for (name in candidates) {
                                launch = packageManager.getLeanbackLaunchIntentForPackage(name)
                                if (launch == null && name == "tv.emby.embyatv") {
                                    launch = packageManager.getLaunchIntentForPackage(name)
                                }
                                if (launch != null) break
                            }
                            if (launch == null) {
                                result.success(false)
                            } else {
                                try {
                                    startActivity(launch)
                                    result.success(true)
                                } catch (_: ActivityNotFoundException) {
                                    result.success(false)
                                } catch (_: SecurityException) {
                                    result.error("LAUNCH_BLOCKED", "Android blocked the Emby launch.", null)
                                }
                            }
                        }
                    }
                    "openEmbyStore" -> {
                        if (!televisionDevice()) {
                            result.error("TV_ONLY", "This action is available only on Android TV.", null)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW,
                                    Uri.parse("market://details?id=tv.emby.embyatv")))
                                result.success(true)
                            } catch (_: ActivityNotFoundException) {
                                try {
                                    startActivity(Intent(Intent.ACTION_VIEW,
                                        Uri.parse("https://play.google.com/store/apps/details?id=tv.emby.embyatv")))
                                    result.success(true)
                                } catch (_: ActivityNotFoundException) {
                                    result.success(false)
                                }
                            }
                        }
                    }
                    "openWeb" -> {
                        if (!televisionDevice()) {
                            result.error("TV_ONLY", "This action is available only on Android TV.", null)
                        } else {
                            val value = call.argument<String>("url") ?: ""
                            val uri = Uri.parse(value)
                            if (uri.scheme !in listOf("https", "http") ||
                                uri.host.isNullOrBlank() || uri.userInfo != null) {
                                result.error("INVALID_URL", "Only HTTP or HTTPS web-app addresses are allowed.", null)
                            } else {
                                try {
                                    startActivity(Intent(Intent.ACTION_VIEW, uri))
                                    result.success(true)
                                } catch (_: ActivityNotFoundException) {
                                    result.success(false)
                                } catch (_: SecurityException) {
                                    result.error("LAUNCH_BLOCKED", "Android blocked this web-app launch.", null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
