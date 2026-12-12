package __PACKAGE__

// Mavae's ears on the phone when the app isn't open. A small foreground service ("Ready for calls"
// in the notification shade) keeps one long-poll open to Home Hub's /api/phone/events with the
// app's own Home Hub sign-in, so a sleeping phone only wakes when there's news:
//   - a call: full-screen call alert with the ringtone (Answer opens the app and picks up, Decline says no)
//   - walkie-talkie: plays out loud straight away (a chirp first), with Reply in the notification
//   - Home Hub notices (messages, memos, missed calls...): ordinary Android notifications
//   - a new version of the app on Home Hub: "Mavae has an update"
// When the app is on screen, the page rings for calls and the app shows the rest itself.

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.net.URLEncoder
import kotlin.concurrent.thread

class CallWatchService : Service() {
    companion object {
        const val CH_RING = "mavae_call_ring_v1"
        const val CH_WATCH = "mavae_call_watch_v1"
        const val CH_TALK = "mavae_talk_v1"
        const val CH_NOTES = "mavae_notes_v1"
        const val CH_UPDATE = "mavae_update_v1"
        const val WATCH_ID = 7100
        const val RING_ID = 7101
        const val TALK_ID = 7102
        const val UPDATE_ID = 7103
        const val ACTION_DECLINE = "mavae.call.DECLINE"
        const val ACTION_SILENCE = "mavae.call.SILENCE"
        const val ACTION_ANSWER = "mavae.call.ANSWER"
        const val ACTION_OPEN = "mavae.OPEN"            // extras: path | talk (a name to reply to) | update
        const val EXTRA_ROOM = "room"

        @Volatile var appVisible = false
        /** The app's screen, when it's running: told about walkie-talkie clips as they play. */
        @Volatile var onTalk: ((Map<String, Any?>) -> Unit)? = null

        fun isOn(c: Context) = MavaeHub.prefs(c).getBoolean("on", false)

        fun start(c: Context, hub: String) {
            MavaeHub.setHub(c, hub)
            MavaeHub.prefs(c).edit().putBoolean("on", true).apply()
            ContextCompat.startForegroundService(c, Intent(c, CallWatchService::class.java))
        }

        fun stop(c: Context) {
            MavaeHub.prefs(c).edit().putBoolean("on", false).apply()
            c.stopService(Intent(c, CallWatchService::class.java))
        }

        /** The app came to the screen: the page rings on its own, so stop the phone's ringing. */
        fun silence(c: Context) {
            if (isOn(c)) try { c.startService(Intent(c, CallWatchService::class.java).setAction(ACTION_SILENCE)) } catch (_: Exception) {}
        }
    }

    private val main = Handler(Looper.getMainLooper())
    @Volatile private var running = false
    @Volatile private var ringingRoom = ""     // the call this phone is ringing (or has rung) for
    private var noteAfter: Long? = null         // null = first look: only start counting
    private var talkAfter: Long? = null
    private var msgAfter: Long? = null
    private var ringtone: Ringtone? = null
    private var status = "Ready for calls"
    private var nextId = 7200

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        channels()
        val n = watchNotification()
        if (Build.VERSION.SDK_INT >= 34) startForeground(WATCH_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(WATCH_ID, n)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!isOn(this)) { stopSelf(); return START_NOT_STICKY }
        when (intent?.action) {
            ACTION_DECLINE -> {
                val room = intent.getStringExtra(EXTRA_ROOM) ?: ringingRoom
                stopRinging()
                thread { try { MavaeHub.request(this, "/api/calls/rooms/${URLEncoder.encode(room, "UTF-8")}/decline", "POST", "{}") } catch (_: Exception) {} }
            }
            ACTION_SILENCE -> stopRinging()
        }
        if (!running) { running = true; thread(name = "mavae-watch") { loop() } }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        stopRinging()
        super.onDestroy()
    }

    // ---------------------------------------------------------------- the feed
    private fun loop() {
        var backoff = 2000L
        while (running && isOn(this)) {
            try {
                if (MavaeHub.hub(this).isEmpty() || MavaeHub.cookie(this).isNullOrEmpty()) { setStatus("Open Mavae and sign in to get calls"); Thread.sleep(30000); continue }
                val q = StringBuilder("/api/phone/events?wait=25&have=").append(URLEncoder.encode(ringingRoom, "UTF-8"))
                noteAfter?.let { q.append("&note=").append(it) }
                talkAfter?.let { q.append("&talk=").append(it) }
                msgAfter?.let { q.append("&msg=").append(it) }
                val (code, text) = MavaeHub.request(this, q.toString(), timeoutMs = 35000)
                if (code == 401 || code == 403) { setStatus("Open Mavae and sign in to get calls"); Thread.sleep(30000); continue }
                if (code !in 200..299) throw IllegalStateException("HTTP $code")
                setStatus("Ready for calls")
                backoff = 2000L
                handle(JSONObject(text))
                Thread.sleep(300)
            } catch (_: InterruptedException) {
                return
            } catch (_: Exception) {
                setStatus("Reconnecting to Home Hub…")
                try { Thread.sleep(backoff) } catch (_: InterruptedException) { return }
                backoff = minOf(backoff * 2, 60000L)
            }
        }
    }

    private fun handle(j: JSONObject) {
        // calls
        val list = j.optJSONArray("ringing")
        val first = if (list != null && list.length() > 0) list.getJSONObject(0) else null
        val room = first?.optString("room") ?: ""
        if (room != ringingRoom) main.post { if (first == null) stopRinging() else ring(first) }
        ringingRoom = room
        // Home Hub notices (only when the app isn't on screen: there you see them anyway)
        val firstNotes = noteAfter == null
        noteAfter = j.optLong("note_top", noteAfter ?: 0)
        j.optJSONArray("notes")?.let { a -> if (!firstNotes && !appVisible) for (i in 0 until a.length()) notice(a.getJSONObject(i)) }
        // Mavae messages (the app's Messages tab), when the app isn't on screen
        val firstMsgs = msgAfter == null
        msgAfter = j.optLong("msg_top", msgAfter ?: 0)
        j.optJSONArray("msgs")?.let { a -> if (!firstMsgs && !appVisible) for (i in 0 until a.length()) mavaeMessage(a.getJSONObject(i)) }
        // walkie-talkie: plays straight away, whether or not the app is open
        talkAfter = j.optLong("talk_top", talkAfter ?: 0)
        j.optJSONArray("talk")?.let { a -> for (i in 0 until a.length()) talk(a.getJSONObject(i)) }
        // a new version of the app
        j.optJSONObject("app")?.let { app ->
            val build = app.optLong("build", 0)
            val told = MavaeHub.prefs(this).getLong("update_told", 0)
            if (build > MavaeHub.version(this).second && build != told && !appVisible) {
                MavaeHub.prefs(this).edit().putLong("update_told", build).apply()
                main.post { updateNotice(app.optString("version")) }
            }
        }
    }

    private fun openIntent(code: Int, fill: Intent.() -> Unit): PendingIntent =
        PendingIntent.getActivity(this, code, Intent(this, MainActivity::class.java).setAction(ACTION_OPEN)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP).apply(fill),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun notice(n: JSONObject) {
        val kind = n.optString("event_type")
        val path = n.optString("url").ifEmpty {
            when {
                kind.startsWith("chat") || kind == "video_call" -> "/messages"
                kind.startsWith("memo") -> "/mavae/app"
                kind.startsWith("poll") -> "/polls"
                kind.startsWith("chore") -> "/chores"
                kind.startsWith("calendar") || kind.startsWith("event") -> "/calendar"
                else -> "/notifications"
            }
        }
        val id = nextId++
        val note = NotificationCompat.Builder(this, CH_NOTES)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle(n.optString("title", "Home Hub"))
            .setContentText(n.optString("message"))
            .setStyle(NotificationCompat.BigTextStyle().bigText(n.optString("message")))
            .setAutoCancel(true)
            .setGroup("mavae_notes")
            .setContentIntent(openIntent(id) { putExtra("path", path) })
            .build()
        main.post { getSystemService(NotificationManager::class.java).notify(id, note) }
    }

    private fun mavaeMessage(m: JSONObject) {
        val from = m.optString("from", "Someone")
        val memo = m.optString("kind") == "memo"
        val text = m.optString("text").ifEmpty {
            when { m.optBoolean("video") -> "🎥 Video message"; m.optBoolean("voice") -> "🎙️ Voice message"; else -> "New message" }
        }
        val id = nextId++
        val note = NotificationCompat.Builder(this, CH_NOTES)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle(if (memo) "📌 Memo from $from" else "💬 $from")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setGroup("mavae_msgs")
            .setContentIntent(openIntent(id) { putExtra("path", "/mavae/messages") })
            .build()
        main.post { getSystemService(NotificationManager::class.java).notify(id, note) }
    }

    private fun talk(t: JSONObject) {
        val id = t.optInt("id")
        val from = t.optString("from", "Someone")
        val secs = t.optDouble("seconds", 0.0)
        val note = NotificationCompat.Builder(this, CH_TALK)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("🎙️ $from")
            .setContentText(if (secs > 0) "Walkie-talkie · ${Math.round(secs)} s" else "Walkie-talkie")
            .setAutoCancel(true)
            .setContentIntent(openIntent(10 + (id % 1000)) { putExtra("talk", from) })
            .addAction(android.R.drawable.ic_btn_speak_now, "Reply", openIntent(2000 + (id % 1000)) { putExtra("talk", from) })
            .build()
        main.post { getSystemService(NotificationManager::class.java).notify(TALK_ID, note) }
        onTalk?.let { cb -> main.post { cb(mapOf("id" to id, "from" to from, "seconds" to secs)) } }
        MavaeHub.play(this, id, markHeard = true)
    }

    private fun updateNotice(version: String) {
        val n = NotificationCompat.Builder(this, CH_UPDATE)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Mavae has an update")
            .setContentText("Version $version is ready. Tap and I'll install it.")
            .setAutoCancel(true)
            .setContentIntent(openIntent(3) { putExtra("update", true) })
            .build()
        getSystemService(NotificationManager::class.java).notify(UPDATE_ID, n)
    }

    // ---------------------------------------------------------------- ringing
    private fun ring(call: JSONObject) {
        stopRinging()
        if (appVisible) return                              // the page on screen rings and shows Answer itself
        val room = call.optString("room")
        val from = call.optString("from", "Someone")
        val voice = call.optString("kind") == "voice"
        val others = call.optJSONArray("others")
        val also = if (others != null && others.length() > 0) " (with ${(0 until others.length()).joinToString(", ") { others.getString(it) }})" else ""
        val pi = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        fun callIntent(answer: Boolean) = Intent(this, MainActivity::class.java).setAction(ACTION_ANSWER).putExtra(EXTRA_ROOM, room)
            .putExtra("answer", answer).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val openPi = PendingIntent.getActivity(this, 1, callIntent(false), pi)
        val decline = Intent(this, CallWatchService::class.java).setAction(ACTION_DECLINE).putExtra(EXTRA_ROOM, room)
        val n = NotificationCompat.Builder(this, CH_RING)
            .setSmallIcon(android.R.drawable.sym_call_incoming)
            .setContentTitle("${if (voice) "📞" else "📹"} $from is calling$also")
            .setContentText(if (voice) "Voice call on Home Hub" else "Video call on Home Hub")
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(true)
            .setTimeoutAfter(60000)
            .setContentIntent(openPi)
            .setFullScreenIntent(openPi, true)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Decline", PendingIntent.getService(this, 2, decline, pi))
            .addAction(android.R.drawable.sym_action_call, "Answer", PendingIntent.getActivity(this, 3, callIntent(true), pi))
            .build()
        n.flags = n.flags or Notification.FLAG_INSISTENT
        getSystemService(NotificationManager::class.java).notify(RING_ID, n)
        try {
            ringtone = RingtoneManager.getRingtone(this, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))?.apply {
                audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
                if (Build.VERSION.SDK_INT >= 28) isLooping = true
                play()
            }
        } catch (_: Exception) {}
        try { vibrator()?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 900, 700), 0)) } catch (_: Exception) {}
        main.postDelayed({ if (ringingRoom == room) stopRinging() }, 60000)
    }

    private fun stopRinging() {
        try { ringtone?.stop() } catch (_: Exception) {}
        ringtone = null
        try { vibrator()?.cancel() } catch (_: Exception) {}
        getSystemService(NotificationManager::class.java).cancel(RING_ID)
    }

    @Suppress("DEPRECATION")
    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= 31) (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        else getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator

    // ---------------------------------------------------------------- notifications
    private fun channels() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_RING, "Incoming calls", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Rings when family calls you on Home Hub"
            setSound(null, null)                         // the service plays the ringtone itself (and stops it)
            enableVibration(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        })
        nm.createNotificationChannel(NotificationChannel(CH_TALK, "Walkie-talkie", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "When someone talks to you (it plays out loud by itself)"
            setSound(null, null)
        })
        nm.createNotificationChannel(NotificationChannel(CH_NOTES, "Messages & memos", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Home Hub messages, memos and other notices"
        })
        nm.createNotificationChannel(NotificationChannel(CH_UPDATE, "App updates", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "When there's a new version of Mavae"
        })
        nm.createNotificationChannel(NotificationChannel(CH_WATCH, "Ready for calls", NotificationManager.IMPORTANCE_MIN).apply {
            description = "Keeps Mavae listening for Home Hub calls and messages"
            setShowBadge(false)
        })
    }

    private fun watchNotification(): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CH_WATCH)
            .setSmallIcon(android.R.drawable.sym_call_incoming)
            .setContentTitle("Mavae")
            .setContentText(status)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setContentIntent(open)
            .build()
    }

    private fun setStatus(s: String) {
        if (s == status) return
        status = s
        main.post { getSystemService(NotificationManager::class.java).notify(WATCH_ID, watchNotification()) }
    }
}

/** Starts the watcher again after the phone restarts (or the app is updated). */
class CallWatchBoot : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (CallWatchService.isOn(context)) {
            try { ContextCompat.startForegroundService(context, Intent(context, CallWatchService::class.java)) } catch (_: Exception) {}
        }
    }
}
