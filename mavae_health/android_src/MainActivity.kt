package __PACKAGE__

// Mavae's hands on the phone. The Flutter side passes requests from the Mavae page
// ({action, ...}) over the "mavae/device" channel; each returns {ok, message, ...}.
// Anything that would act for the person without a tap (texts) opens the right app
// pre-filled instead, and permissions are asked for the first time they're needed.

import android.Manifest
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.util.Base64
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import java.io.ByteArrayOutputStream
import java.io.File
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.AlarmClock
import android.provider.ContactsContract
import android.provider.MediaStore
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.KeyEvent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var pendingLink: String? = null   // a pairing link (mavae://connect?...) the app hasn't read yet

    // Food photos: the camera app or the gallery hands a picture back here.
    private var photoResult: MethodChannel.Result? = null
    private var photoFile: File? = null
    private val takePicture = registerForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
        val f = photoFile
        finishPhoto(if (saved && f != null && f.length() > 0) f.readBytes() else null, "No photo was taken.")
    }
    private val pickPicture = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        val bytes = try { uri?.let { contentResolver.openInputStream(it)?.use { s -> s.readBytes() } } } catch (e: Exception) { null }
        finishPhoto(bytes, "No photo was picked.")
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        keepLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (keepLink(intent)) channel?.invokeMethod("link", null)
    }

    private fun keepLink(i: Intent?): Boolean {
        val data = i?.data ?: return false
        if (data.scheme != "mavae") return false
        pendingLink = data.toString()
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mavae/device")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            val args = (call.arguments as? Map<*, *>) ?: emptyMap<Any, Any>()
            if (call.method != "run") { result.notImplemented(); return@setMethodCallHandler }
            val action = args["action"] as? String ?: ""
            if (action == "listen") { listen(result); return@setMethodCallHandler }
            if (action == "scan_barcode") { scanBarcode(result); return@setMethodCallHandler }
            if (action == "take_photo" || action == "pick_photo") { photo(action, result); return@setMethodCallHandler }
            val out = try { run(action, args) } catch (e: Exception) { fail("Something went wrong: ${e.message ?: e.javaClass.simpleName}") }
            result.success(out)
        }
    }

    private fun ok(message: String = "", extra: Map<String, Any?> = emptyMap()) = mapOf("ok" to true, "message" to message) + extra
    private fun fail(message: String) = mapOf("ok" to false, "message" to message)
    private fun str(a: Map<*, *>, k: String) = (a[k] as? String)?.trim() ?: ""
    private fun int(a: Map<*, *>, k: String, d: Int = 0) = (a[k] as? Number)?.toInt() ?: d
    private fun bool(a: Map<*, *>, k: String, d: Boolean = false) = (a[k] as? Boolean) ?: d

    private fun start(intent: Intent, what: String): Map<String, Any?> = try {
        startActivity(intent); ok()
    } catch (e: ActivityNotFoundException) {
        fail("No app on this phone can $what.")
    } catch (e: SecurityException) {
        fail("Android didn't allow that: ${e.message}")
    }

    private fun has(permission: String) = ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED
    private fun ask(permission: String, why: String): Map<String, Any?> {
        ActivityCompat.requestPermissions(this, arrayOf(permission), 41)
        return fail("$why Tap Allow, then ask me again.")
    }

    private fun run(action: String, a: Map<*, *>): Map<String, Any?> = when (action) {
        "take_link" -> { val link = pendingLink; pendingLink = null; ok("", mapOf("url" to link)) }
        "device_info" -> ok("", mapOf("model" to "${Build.MANUFACTURER} ${Build.MODEL}", "android" to Build.VERSION.RELEASE, "sdk" to Build.VERSION.SDK_INT))
        "capabilities" -> ok("", mapOf("actions" to listOf("alarm", "timer", "call", "sms", "navigate", "open_app", "open_url", "torch",
            "volume", "media", "dnd", "ring", "battery", "panel", "listen", "scan_barcode", "take_photo", "pick_photo")))
        "alarm" -> start(Intent(AlarmClock.ACTION_SET_ALARM)
            .putExtra(AlarmClock.EXTRA_HOUR, int(a, "hour"))
            .putExtra(AlarmClock.EXTRA_MINUTES, int(a, "minute"))
            .putExtra(AlarmClock.EXTRA_MESSAGE, str(a, "label").ifEmpty { "Mavae" })
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true), "set alarms")
        "timer" -> start(Intent(AlarmClock.ACTION_SET_TIMER)
            .putExtra(AlarmClock.EXTRA_LENGTH, int(a, "seconds", 60))
            .putExtra(AlarmClock.EXTRA_MESSAGE, str(a, "label").ifEmpty { "Mavae" })
            .putExtra(AlarmClock.EXTRA_SKIP_UI, true), "set timers")
        "call" -> call(str(a, "to"))
        "sms" -> sms(str(a, "to"), str(a, "message"))
        "navigate" -> navigate(str(a, "destination"))
        "open_app" -> openApp(str(a, "app"))
        "open_url" -> start(Intent(Intent.ACTION_VIEW, Uri.parse(str(a, "url"))), "open that link")
        "torch" -> torch(bool(a, "on", true))
        "volume" -> volume(a)
        "media" -> media(str(a, "key"))
        "dnd" -> dnd(bool(a, "on", true))
        "ring" -> ring()
        "battery" -> battery()
        "panel" -> panel(str(a, "panel"))
        else -> fail("I don't know how to \"$action\" on a phone yet.")
    }

    // ---- people: a name from contacts, or a number as said
    private fun numberFor(who: String): String? {
        val digits = who.filter { it.isDigit() || it == '+' }
        if (digits.length >= 3 && who.none { it.isLetter() }) return digits
        if (!has(Manifest.permission.READ_CONTACTS)) return null
        val phone = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val cols = arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER)
        for (pattern in listOf(who, "$who %", "% $who", "%$who%")) {
            contentResolver.query(phone, cols, "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?", arrayOf(pattern),
                "${ContactsContract.CommonDataKinds.Phone.IS_SUPER_PRIMARY} DESC")?.use { c ->
                if (c.moveToFirst()) return c.getString(1)
            }
        }
        return null
    }

    private fun call(who: String): Map<String, Any?> {
        if (who.any { it.isLetter() } && !has(Manifest.permission.READ_CONTACTS)) return ask(Manifest.permission.READ_CONTACTS, "To call people by name I need to see your contacts.")
        val number = numberFor(who) ?: return fail("I couldn't find $who in your contacts.")
        val tel = Uri.parse("tel:" + Uri.encode(number))
        return if (has(Manifest.permission.CALL_PHONE)) start(Intent(Intent.ACTION_CALL, tel), "make calls")
        else { ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CALL_PHONE), 42); start(Intent(Intent.ACTION_DIAL, tel), "make calls") + mapOf("message" to "Tap call (allow calls and I'll dial straight through next time).") }
    }

    private fun sms(who: String, text: String): Map<String, Any?> {
        if (who.any { it.isLetter() } && !has(Manifest.permission.READ_CONTACTS)) return ask(Manifest.permission.READ_CONTACTS, "To text people by name I need to see your contacts.")
        val number = numberFor(who) ?: return fail("I couldn't find $who in your contacts.")
        return start(Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:" + Uri.encode(number))).putExtra("sms_body", text), "send texts")
    }

    private fun navigate(dest: String): Map<String, Any?> {
        val maps = Intent(Intent.ACTION_VIEW, Uri.parse("google.navigation:q=" + Uri.encode(dest))).setPackage("com.google.android.apps.maps")
        return try { startActivity(maps); ok() } catch (e: ActivityNotFoundException) {
            start(Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=" + Uri.encode(dest))), "show directions")
        }
    }

    // ---- apps: by the name on the home screen ("Spotify", "camera", "settings")
    private fun openApp(name: String): Map<String, Any?> {
        val low = name.lowercase()
        when (low) {
            "camera" -> return start(Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA), "take photos")
            "settings" -> return start(Intent(Settings.ACTION_SETTINGS), "open settings")
        }
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val apps = packageManager.queryIntentActivities(launcher, 0)
        val labelled = apps.map { it to it.loadLabel(packageManager).toString() }
        val pick = labelled.firstOrNull { it.second.equals(name, true) } ?: labelled.firstOrNull { it.second.lowercase().startsWith(low) }
            ?: labelled.firstOrNull { it.second.lowercase().contains(low) } ?: return fail("I couldn't find an app called $name.")
        val intent = packageManager.getLaunchIntentForPackage(pick.first.activityInfo.packageName) ?: return fail("${pick.second} can't be opened.")
        return start(intent, "open ${pick.second}") + mapOf("message" to "Opening ${pick.second}.")
    }

    private fun torch(on: Boolean): Map<String, Any?> {
        val cm = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val id = cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true }
            ?: return fail("This phone has no flashlight.")
        cm.setTorchMode(id, on)
        return ok()
    }

    private fun volume(a: Map<*, *>): Map<String, Any?> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val s = AudioManager.STREAM_MUSIC
        when {
            a.containsKey("level") -> am.setStreamVolume(s, Math.round(am.getStreamMaxVolume(s) * int(a, "level") / 100f), AudioManager.FLAG_SHOW_UI)
            a.containsKey("mute") -> am.adjustStreamVolume(s, if (bool(a, "mute")) AudioManager.ADJUST_MUTE else AudioManager.ADJUST_UNMUTE, AudioManager.FLAG_SHOW_UI)
            else -> am.adjustStreamVolume(s, if (int(a, "step", 1) > 0) AudioManager.ADJUST_RAISE else AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
        }
        return ok()
    }

    private fun media(key: String): Map<String, Any?> {
        val code = when (key) {
            "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
            "play" -> KeyEvent.KEYCODE_MEDIA_PLAY
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "previous" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            else -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
        }
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        return ok()
    }

    private fun dnd(on: Boolean): Map<String, Any?> {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!nm.isNotificationPolicyAccessGranted) {
            start(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS), "change Do Not Disturb")
            return fail("Turn on Mavae in this list so I can change Do Not Disturb, then ask me again.")
        }
        nm.setInterruptionFilter(if (on) NotificationManager.INTERRUPTION_FILTER_PRIORITY else NotificationManager.INTERRUPTION_FILTER_ALL)
        return ok()
    }

    private fun ring(): Map<String, Any?> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        val tone = RingtoneManager.getRingtone(this, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM))
            ?: return fail("This phone has no alarm sound.")
        tone.play()
        main.postDelayed({ try { tone.stop() } catch (ignored: Exception) {} }, 15000)
        return ok("Ringing for 15 seconds. Follow the sound! 🔔")
    }

    private fun battery(): Map<String, Any?> {
        val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val pct = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val charging = bm.isCharging
        return ok("Your battery is at $pct%${if (charging) " and charging ⚡" else if (pct <= 20) ". Time to plug in! 🔌" else "."}", mapOf("percent" to pct, "charging" to charging))
    }

    private fun panel(which: String): Map<String, Any?> {
        val intent = when {
            which == "bluetooth" -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && which == "wifi" -> Intent(Settings.Panel.ACTION_WIFI)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && which == "internet" -> Intent(Settings.Panel.ACTION_INTERNET_CONNECTIVITY)
            which == "hotspot" -> Intent(Settings.ACTION_WIRELESS_SETTINGS)
            else -> Intent(Settings.ACTION_WIFI_SETTINGS)
        }
        return start(intent, "open those settings")
    }

    // ---- food: barcodes (Google's scanner, no camera permission needed) and meal photos
    private fun scanBarcode(result: MethodChannel.Result) {
        val options = GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_EAN_13, Barcode.FORMAT_EAN_8, Barcode.FORMAT_UPC_A, Barcode.FORMAT_UPC_E)
            .build()
        var done = false
        fun finish(out: Map<String, Any?>) { if (!done) { done = true; result.success(out) } }
        try {
            GmsBarcodeScanning.getClient(this, options).startScan()
                .addOnSuccessListener { code -> finish(if (code.rawValue.isNullOrBlank()) fail("I couldn't read that barcode.") else ok("", mapOf("code" to code.rawValue))) }
                .addOnCanceledListener { finish(fail("")) }
                .addOnFailureListener { e -> finish(fail("The scanner didn't start: ${e.message ?: "try again"}")) }
        } catch (e: Exception) {
            finish(fail("The scanner isn't available on this phone. Type the barcode number instead."))
        }
    }

    private fun photo(action: String, result: MethodChannel.Result) {
        photoResult?.success(fail("Cancelled."))
        photoResult = result
        try {
            if (action == "pick_photo") { pickPicture.launch("image/*"); return }
            val dir = File(cacheDir, "photos").apply { mkdirs() }
            val f = File(dir, "meal.jpg").apply { if (exists()) delete() }
            photoFile = f
            takePicture.launch(FileProvider.getUriForFile(this, "$packageName.mavae.files", f))
        } catch (e: Exception) {
            finishPhoto(null, "The camera didn't open: ${e.message ?: "try again"}")
        }
    }

    private fun finishPhoto(bytes: ByteArray?, why: String) {
        val r = photoResult ?: return
        photoResult = null
        if (bytes == null || bytes.isEmpty()) { r.success(fail(why)); return }
        val out = try { shrink(bytes) } catch (e: Exception) { null }
        if (out == null) { r.success(fail("That photo couldn't be read.")); return }
        r.success(ok("", mapOf("data" to Base64.encodeToString(out, Base64.NO_WRAP), "mime" to "image/jpeg")))
    }

    // Upright and at most 1600 px, so it travels quickly to Home Hub.
    private fun shrink(bytes: ByteArray): ByteArray {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= 1600 || bounds.outHeight / (sample * 2) >= 1600) sample *= 2
        var bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw IllegalArgumentException("not an image")
        val turn = try {
            when (ExifInterface(bytes.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
        } catch (e: Exception) { 0f }
        if (turn != 0f) bmp = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, Matrix().apply { postRotate(turn) }, true)
        val scale = minOf(1f, 1600f / maxOf(bmp.width, bmp.height))
        if (scale < 1f) bmp = Bitmap.createScaledBitmap(bmp, (bmp.width * scale).toInt(), (bmp.height * scale).toInt(), true)
        return ByteArrayOutputStream().use { o -> bmp.compress(Bitmap.CompressFormat.JPEG, 85, o); o.toByteArray() }
    }

    // ---- the mic: the phone's own speech recognition
    private fun listen(result: MethodChannel.Result) {
        if (!has(Manifest.permission.RECORD_AUDIO)) { result.success(ask(Manifest.permission.RECORD_AUDIO, "I need the microphone to hear you.")); return }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) { result.success(fail("Speech recognition isn't available on this phone.")); return }
        val sr = SpeechRecognizer.createSpeechRecognizer(this)
        var done = false
        fun finish(out: Map<String, Any?>) {
            if (done) return
            done = true
            try { sr.destroy() } catch (ignored: Exception) {}
            result.success(out)
        }
        sr.setRecognitionListener(object : RecognitionListener {
            override fun onResults(results: Bundle?) {
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: ""
                finish(if (text.isNotBlank()) ok("", mapOf("text" to text)) else fail("I didn't catch that."))
            }
            override fun onError(error: Int) { finish(fail("I didn't catch that. Tap 🎙️ and try again.")) }
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(partialResults: Bundle?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        sr.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1))
        main.postDelayed({ finish(fail("I didn't hear anything.")) }, 25000)
    }
}
