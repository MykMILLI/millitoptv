package com.example.millitop_tv

import android.util.Log
import android.os.SystemClock
import android.view.KeyEvent

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.nfc.NdefMessage
import android.nfc.NdefRecord
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.Ndef
import android.nfc.tech.NdefFormatable
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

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

    /// Why this app's earlier processes ended (Android 11+): crash, native
    /// crash, ANR, killed for memory and so on. The OS keeps the last few, so
    /// a crash that happened while nobody could look is still readable on the
    /// next launch.
    private fun recentExitReasons(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        return try {
            val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            manager.getHistoricalProcessExitReasons(packageName, 0, 10).map { info ->
                mapOf(
                    "timestamp" to info.timestamp,
                    "reason" to exitReasonName(info.reason),
                    "description" to info.description,
                    "process" to info.processName,
                    "importance" to info.importance,
                    "pssKb" to info.pss,
                    "rssKb" to info.rss,
                    "status" to info.status,
                    // A freeze (ANR) comes with the threads' stacks as text: the first part says where it hung.
                    "trace" to if (info.reason == ApplicationExitInfo.REASON_ANR) readTrace(info) else null
                )
            }
        } catch (e: Exception) {
            Log.w("MillitopExit", "Could not read exit reasons", e)
            emptyList()
        }
    }

    private fun readTrace(info: ApplicationExitInfo): String? = try {
        info.traceInputStream?.use { stream ->
            val bytes = ByteArray(24000)
            var read = 0
            while (read < bytes.size) {
                val n = stream.read(bytes, read, bytes.size - read)
                if (n <= 0) break
                read += n
            }
            String(bytes, 0, read, Charsets.UTF_8)
        }
    } catch (e: Exception) {
        null
    }

    /// What this device is, for the dashboard's device logs (model, Android version, memory, CPU, screen).
    private fun deviceInfo(): Map<String, Any?> {
        val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory = ActivityManager.MemoryInfo().also { manager.getMemoryInfo(it) }
        val metrics = resources.displayMetrics
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "device" to Build.DEVICE,
            "android" to Build.VERSION.RELEASE,
            "sdk" to Build.VERSION.SDK_INT,
            "ramMb" to (memory.totalMem / (1024 * 1024)),
            "availRamMb" to (memory.availMem / (1024 * 1024)),
            "lowRamDevice" to manager.isLowRamDevice,
            "appMemoryClassMb" to manager.memoryClass,
            "cores" to Runtime.getRuntime().availableProcessors(),
            "abis" to Build.SUPPORTED_ABIS.joinToString(","),
            "screen" to "${metrics.widthPixels}x${metrics.heightPixels}@${metrics.densityDpi}dpi",
            "tv" to televisionDevice()
        )
    }

    private fun exitReasonName(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_ANR -> "ANR"
        ApplicationExitInfo.REASON_CRASH -> "CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        ApplicationExitInfo.REASON_EXIT_SELF -> "EXIT_SELF"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "USER_REQUESTED"
        ApplicationExitInfo.REASON_USER_STOPPED -> "USER_STOPPED"
        else -> "OTHER_$reason"
    }

    private fun televisionDevice(): Boolean {
        val mode = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        return mode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CrashRecorder.install(filesDir)
        registerNfcChannel(flutterEngine)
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
                    "requestLocalNetwork" -> requestLocalNetworkPermission(result)
                    "exitReasons" -> result.success(recentExitReasons())
                    "lastCrash" -> result.success(CrashRecorder.take(filesDir))
                    "deviceInfo" -> result.success(deviceInfo())
                    else -> result.notImplemented()
                }
            }
    }

    private var pendingLocalNetwork: MethodChannel.Result? = null
    private val localNetworkRequestCode = 4137
    private val localNetworkPermission = "android.permission.ACCESS_LOCAL_NETWORK"

    /**
     * Android 17 (API 37) blocks local-network traffic, including Cast device
     * discovery, until this permission is granted. Older versions allow it.
     */
    private fun requestLocalNetworkPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 37 ||
            checkSelfPermission(localNetworkPermission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (pendingLocalNetwork != null) {
            result.error("BUSY", "A local network request is already showing.", null)
            return
        }
        pendingLocalNetwork = result
        requestPermissions(arrayOf(localNetworkPermission), localNetworkRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == localNetworkRequestCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingLocalNetwork?.success(granted)
            pendingLocalNetwork = null
        }
    }

    private var pendingNfcWrite: MethodChannel.Result? = null

    private fun registerNfcChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "millitop/nfc")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "availability" -> {
                        val adapter = NfcAdapter.getDefaultAdapter(this)
                        result.success(
                            when {
                                adapter == null -> "none"
                                !adapter.isEnabled -> "off"
                                else -> "on"
                            }
                        )
                    }
                    "castSettings" -> result.success(openCastSettings())
                    "write" -> startNfcWrite(call.argument<String>("uri") ?: "", result)
                    "cancel" -> {
                        stopNfcWrite("cancelled")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Opens Android's own "Cast screen" picker, which lists Chromecasts and
    // Miracast displays and mirrors the whole screen to the one you pick.
    private fun openCastSettings(): Boolean {
        val attempts = listOf(
            Intent("android.settings.CAST_SETTINGS"),
            Intent("com.samsung.smartview.action.SMART_VIEW"),
            Intent(android.provider.Settings.ACTION_WIFI_SETTINGS)
        )
        for (intent in attempts) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }

    private fun startNfcWrite(uri: String, result: MethodChannel.Result) {
        val adapter = NfcAdapter.getDefaultAdapter(this)
        if (adapter == null || !adapter.isEnabled || uri.isEmpty()) {
            result.success("unavailable")
            return
        }
        stopNfcWrite("cancelled")
        pendingNfcWrite = result
        adapter.enableReaderMode(
            this,
            NfcAdapter.ReaderCallback { tag ->
                val outcome = writeNfcTag(tag, uri)
                runOnUiThread { stopNfcWrite(outcome) }
            },
            NfcAdapter.FLAG_READER_NFC_A or
                NfcAdapter.FLAG_READER_NFC_B or
                NfcAdapter.FLAG_READER_NFC_F or
                NfcAdapter.FLAG_READER_NFC_V or
                NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS,
            null
        )
    }

    private fun stopNfcWrite(outcome: String) {
        try {
            NfcAdapter.getDefaultAdapter(this)?.disableReaderMode(this)
        } catch (_: Exception) {
        }
        val reply = pendingNfcWrite
        pendingNfcWrite = null
        reply?.success(outcome)
    }

    private fun writeNfcTag(tag: Tag, uri: String): String {
        return try {
            val message = NdefMessage(arrayOf(NdefRecord.createUri(uri)))
            val ndef = Ndef.get(tag)
            if (ndef != null) {
                ndef.connect()
                try {
                    if (!ndef.isWritable) return "readonly"
                    if (ndef.maxSize < message.toByteArray().size) return "toosmall"
                    ndef.writeNdefMessage(message)
                    "ok"
                } finally {
                    ndef.close()
                }
            } else {
                val formatable = NdefFormatable.get(tag) ?: return "unsupported"
                formatable.connect()
                try {
                    formatable.format(message)
                    "ok"
                } finally {
                    formatable.close()
                }
            }
        } catch (e: Exception) {
            "error: ${e.message ?: "tag was moved away too soon"}"
        }
    }

    override fun onPause() {
        stopNfcWrite("cancelled")
        super.onPause()
    }
}

/// Writes a Java/Kotlin crash's stack to a file before the app dies, so the next launch can send it to
/// the dashboard (Android's own exit record only says "crash", without where).
class CrashRecorder private constructor(
    private val dir: File,
    private val previous: Thread.UncaughtExceptionHandler?
) : Thread.UncaughtExceptionHandler {
    override fun uncaughtException(thread: Thread, error: Throwable) {
        try {
            File(dir, FILE).writeText(
                "${System.currentTimeMillis()}\n${thread.name}\n${Log.getStackTraceString(error)}".take(24000)
            )
        } catch (_: Exception) {
        }
        previous?.uncaughtException(thread, error)
    }

    companion object {
        private const val FILE = "last_crash.txt"

        fun install(dir: File) {
            val current = Thread.getDefaultUncaughtExceptionHandler()
            if (current is CrashRecorder) return
            Thread.setDefaultUncaughtExceptionHandler(CrashRecorder(dir, current))
        }

        /// The crash saved last time ({at, thread, stack}), once; null when there wasn't one.
        fun take(dir: File): Map<String, Any?>? {
            val file = File(dir, FILE)
            if (!file.exists()) return null
            return try {
                val lines = file.readText().split("\n", limit = 3)
                file.delete()
                mapOf("at" to lines.getOrNull(0)?.toLongOrNull(), "thread" to lines.getOrNull(1), "stack" to lines.getOrNull(2))
            } catch (_: Exception) {
                file.delete()
                null
            }
        }
    }
}
