package __PACKAGE__

// Talking to Home Hub from the phone itself, signed in as whoever is signed in to the app's
// Home Hub pages (the WebView's cookies): JSON requests, the walkie-talkie (record, send, play),
// and app updates (download, check, hand to Android's installer).

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

object MavaeHub {
    private val main = Handler(Looper.getMainLooper())

    fun prefs(c: Context) = c.getSharedPreferences("mavae_calls", Context.MODE_PRIVATE)
    fun hub(c: Context) = (prefs(c).getString("hub", "") ?: "").trimEnd('/')
    fun setHub(c: Context, hub: String) { if (hub.isNotBlank()) prefs(c).edit().putString("hub", hub.trim().trimEnd('/')).apply() }

    fun cookie(c: Context): String? {
        val hub = hub(c)
        if (hub.isEmpty()) return null
        if (Looper.myLooper() == Looper.getMainLooper()) return try { CookieManager.getInstance().getCookie(hub) } catch (_: Exception) { null }
        var out: String? = null
        val done = CountDownLatch(1)
        main.post { out = try { CookieManager.getInstance().getCookie(hub) } catch (_: Exception) { null }; done.countDown() }
        done.await(3, TimeUnit.SECONDS)
        return out
    }

    private fun open(c: Context, path: String, method: String, timeoutMs: Int): HttpURLConnection {
        val conn = URL(hub(c) + path).openConnection() as HttpURLConnection
        conn.requestMethod = method
        conn.connectTimeout = 10000
        conn.readTimeout = timeoutMs
        conn.setRequestProperty("Accept", "application/json")
        conn.setRequestProperty("User-Agent", "MavaeApp/${version(c).first} (Android)")
        cookie(c)?.let { conn.setRequestProperty("Cookie", it) }
        return conn
    }

    /** GET or POST JSON as the signed-in person. Returns (HTTP status, body). Call off the main thread. */
    fun request(c: Context, path: String, method: String = "GET", body: String? = null, timeoutMs: Int = 20000): Pair<Int, String> {
        val conn = open(c, path, method, timeoutMs)
        try {
            if (body != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.outputStream.use { it.write(body.toByteArray()) }
            }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)?.bufferedReader()?.use { it.readText() } ?: ""
            return code to text
        } finally { conn.disconnect() }
    }

    fun download(c: Context, path: String, to: File, timeoutMs: Int = 60000): Int {
        val conn = open(c, path, "GET", timeoutMs)
        try {
            val code = conn.responseCode
            if (code in 200..299) { to.parentFile?.mkdirs(); conn.inputStream.use { i -> to.outputStream().use { o -> i.copyTo(o) } } }
            return code
        } finally { conn.disconnect() }
    }

    @Suppress("DEPRECATION")
    fun version(c: Context): Pair<String, Long> = try {
        val p = c.packageManager.getPackageInfo(c.packageName, 0)
        (p.versionName ?: "") to (if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else p.versionCode.toLong())
    } catch (_: Exception) { "" to 0L }

    /** JSON text -> plain Kotlin maps and lists (for Flutter). */
    fun plain(v: Any?): Any? = when (v) {
        is JSONObject -> v.keys().asSequence().associateWith { plain(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { plain(v.get(it)) }
        JSONObject.NULL -> null
        else -> v
    }

    // ---------------------------------------------------------------- walkie-talkie: recording
    private var recorder: MediaRecorder? = null
    private var recFile: File? = null
    private var recStarted = 0L

    @Suppress("DEPRECATION")
    fun startRecording(c: Context): String? {
        stopRecorder()
        val f = File(c.cacheDir, "talk/out-${System.currentTimeMillis()}.m4a")
        f.parentFile?.mkdirs()
        return try {
            val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(c) else MediaRecorder()
            r.setAudioSource(MediaRecorder.AudioSource.VOICE_COMMUNICATION)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioChannels(1)
            r.setAudioSamplingRate(44100)
            r.setAudioEncodingBitRate(64000)
            r.setMaxDuration(61000)
            r.setOutputFile(f.absolutePath)
            r.prepare()
            r.start()
            recorder = r; recFile = f; recStarted = SystemClock.elapsedRealtime()
            null
        } catch (e: Exception) { stopRecorder(); "The microphone didn't start: ${e.message ?: e.javaClass.simpleName}" }
    }

    private fun stopRecorder(): Pair<File?, Double> {
        val r = recorder ?: return null to 0.0
        val secs = (SystemClock.elapsedRealtime() - recStarted) / 1000.0
        recorder = null
        val ok = try { r.stop(); true } catch (_: Exception) { false }   // stop() throws when nothing was recorded
        try { r.release() } catch (_: Exception) {}
        val f = recFile; recFile = null
        return (if (ok) f else null) to secs
    }

    /** Stops recording; sends it to `to` unless `send` is false. Call off the main thread. */
    fun stopAndSend(c: Context, send: Boolean, to: List<String>): Map<String, Any?> {
        val (file, secs) = stopRecorder()
        if (!send) { file?.delete(); return mapOf("ok" to true, "sent" to false) }
        if (file == null || secs < 0.6) { file?.delete(); return mapOf("ok" to false, "message" to "Hold the button the whole time you talk.") }
        if (to.isEmpty()) { file.delete(); return mapOf("ok" to false, "message" to "Pick who to talk to.") }
        return try {
            val boundary = "mavae${System.currentTimeMillis()}"
            val conn = open(c, "/api/talk", "POST", 30000)
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
            conn.outputStream.use { o ->
                fun field(name: String, value: String) = o.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n".toByteArray())
                field("to", to.joinToString(","))
                field("seconds", String.format(java.util.Locale.US, "%.1f", minOf(secs, 60.0)))
                o.write("--$boundary\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"talk.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".toByteArray())
                file.inputStream().use { it.copyTo(o) }
                o.write("\r\n--$boundary--\r\n".toByteArray())
            }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)?.bufferedReader()?.use { it.readText() } ?: ""
            conn.disconnect()
            val j = try { JSONObject(text) } catch (_: Exception) { JSONObject() }
            if (code in 200..299 && j.optBoolean("ok")) mapOf("ok" to true, "sent" to true, "seconds" to secs, "to" to plain(j.optJSONArray("sent")))
            else mapOf("ok" to false, "message" to (j.optString("error").ifEmpty { if (code == 401) "Sign in to Home Hub in the Mavae tab first." else "It didn't send (HTTP $code)." }))
        } catch (e: Exception) {
            mapOf("ok" to false, "message" to "It didn't send: ${e.message ?: e.javaClass.simpleName}")
        } finally { file.delete() }
    }

    // ---------------------------------------------------------------- walkie-talkie: playing
    private val queue = ArrayDeque<Pair<Int, () -> Unit>>()
    private var player: MediaPlayer? = null
    private var focus: AudioFocusRequest? = null

    /** Plays clip `id` (after the ones already playing). Call off the main thread. */
    fun play(c: Context, id: Int, markHeard: Boolean, done: () -> Unit = {}) {
        val f = File(c.cacheDir, "talk/in-$id.m4a")
        if (!f.exists() && download(c, "/api/talk/clip/$id", f) !in 200..299) { done(); return }
        main.post {
            queue.addLast(id to {
                if (markHeard) Thread { try { request(c, "/api/talk/clip/$id/heard", "POST", "{}") } catch (_: Exception) {} }.start()
                done()
            })
            if (player == null) next(c)
        }
    }

    private fun next(c: Context) {
        val (id, after) = queue.removeFirstOrNull() ?: run { releaseFocus(c); return }
        val f = File(c.cacheDir, "talk/in-$id.m4a")
        val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val attrs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        if (Build.VERSION.SDK_INT >= 26 && focus == null) {
            focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(attrs).build().also { am.requestAudioFocus(it) }
        }
        try { val tg = ToneGenerator(AudioManager.STREAM_MUSIC, 70); tg.startTone(ToneGenerator.TONE_PROP_BEEP, 120); main.postDelayed({ tg.release() }, 400) } catch (_: Exception) {}
        val p = MediaPlayer()
        player = p
        try {
            p.setAudioAttributes(attrs)
            p.setDataSource(f.absolutePath)
            p.setOnCompletionListener { it.release(); player = null; after(); main.postDelayed({ next(c) }, 250) }
            p.setOnErrorListener { mp, _, _ -> mp.release(); player = null; after(); next(c); true }
            p.prepare()
            main.postDelayed({ try { p.start() } catch (_: Exception) {} }, 200)   // after the chirp
        } catch (_: Exception) { try { p.release() } catch (_: Exception) {}; player = null; after(); next(c) }
    }

    private fun releaseFocus(c: Context) {
        val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= 26) focus?.let { am.abandonAudioFocusRequest(it) }
        focus = null
    }

    // ---------------------------------------------------------------- app updates
    /** What Home Hub has, compared with this app. Call off the main thread. */
    fun updateInfo(c: Context): Map<String, Any?> {
        val (name, code) = version(c)
        val (status, text) = request(c, "/api/mavae/android")
        if (status == 401) return mapOf("ok" to false, "message" to "Sign in to Home Hub first.", "current" to name)
        val j = try { JSONObject(text) } catch (_: Exception) { JSONObject() }
        val build = j.optLong("build", 0)
        return mapOf("ok" to (status in 200..299), "current" to name, "current_build" to code, "version" to j.optString("version"),
            "build" to build, "available" to (j.optBoolean("available") && build > code), "notes" to j.optString("notes"),
            "size_mb" to j.optDouble("size_mb", 0.0))
    }

    /** Downloads the new app, checks it is exactly what the build script uploaded, and opens Android's installer. */
    fun installUpdate(c: Context): Map<String, Any?> {
        val (status, text) = request(c, "/api/mavae/android")
        val j = try { JSONObject(text) } catch (_: Exception) { JSONObject() }
        if (status !in 200..299 || !j.optBoolean("available")) return mapOf("ok" to false, "message" to "No update is waiting on Home Hub.")
        if (Build.VERSION.SDK_INT >= 26 && !c.packageManager.canRequestPackageInstalls()) {
            c.startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, android.net.Uri.parse("package:${c.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            return mapOf("ok" to false, "needs_permission" to true,
                "message" to "Turn on \"Allow from this source\" for Mavae, come back, and tap Update again.")
        }
        val dir = File(c.cacheDir, "updates").apply { mkdirs(); listFiles()?.forEach { it.delete() } }
        val apk = File(dir, "Mavae-${j.optLong("build")}.apk")
        val code = download(c, "/download/mavae-android", apk, 180000)
        if (code !in 200..299) return mapOf("ok" to false, "message" to "The download didn't finish (HTTP $code). Try again.")
        val want = j.optString("sha256").lowercase()
        if (want.length == 64) {
            val md = MessageDigest.getInstance("SHA-256")
            apk.inputStream().use { i -> val buf = ByteArray(65536); while (true) { val n = i.read(buf); if (n < 0) break; md.update(buf, 0, n) } }
            val got = md.digest().joinToString("") { "%02x".format(it) }
            if (got != want) { apk.delete(); return mapOf("ok" to false, "message" to "The download didn't match the update on Home Hub. Try again.") }
        }
        val uri = FileProvider.getUriForFile(c, "${c.packageName}.mavae.files", apk)
        c.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
        return mapOf("ok" to true, "message" to "Android is asking to install the update. Tap Update (or Install).")
    }
}
