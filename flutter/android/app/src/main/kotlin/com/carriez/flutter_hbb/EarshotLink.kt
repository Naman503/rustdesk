package com.carriez.flutter_hbb

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.ArrayDeque
import java.util.Locale
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlin.concurrent.thread

/**
 * Earshot's voice straight from the Mac (not through RustDesk's screen-share audio).
 *
 * Earshot sends its finished sound and the position of each word over Tailscale
 * (frames: 1-byte type, 4-byte big-endian length, payload; see Earshot's PhoneLinkWire).
 * This plays it with a small head start so network hiccups never make gaps, and tells
 * Dart which stream position is being heard, so the highlight follows the voice.
 */
object EarshotLink {
    private const val TAG = "EarshotLink"
    private const val PORT = 47120
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var screen: BinaryMessenger? = null

    @Volatile private var host: String? = null
    /** Goes up with every connect and disconnect, so an old link's thread ends. Main thread writes. */
    @Volatile private var generation = 0
    @Volatile private var socket: Socket? = null
    @Volatile private var out: DataOutputStream? = null
    @Volatile private var player: Player? = null
    /** The Mac's microphone, while Listen is on. Link thread only, but released from others. */
    @Volatile private var micPlayer: Player? = null
    @Volatile private var micWanted = false
    @Volatile private var micMuted = false
    /** When the Mac last sent anything on this link, or 0. Link thread only. */
    @Volatile private var heardAt = 0L
    /** The Mac's random number for this connection. */
    @Volatile private var nonce: ByteArray? = null

    /** One key per Mac, so no other computer can use a proof meant for that one. */
    private var keyDir: File? = null

    /** Between packets the phone's Wi-Fi naps to save battery, and everything, the picture
     *  too, waits for it to wake: tens of ms each time. Held while a Mac is on screen. */
    private var awake: WifiManager.WifiLock? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        // A new screen starts from nothing; an old one's link could play on unseen.
        disconnect()
        screen = messenger
        micMuted = false
        // Not in Android's cloud backup: these keys let their holder control the Mac.
        keyDir = context.noBackupFilesDir
        if (awake == null) {
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                else WifiManager.WIFI_MODE_FULL_HIGH_PERF
            awake = wifi.createWifiLock(mode, "rustdesk:earshot").apply { setReferenceCounted(false) }
        }
        channel = MethodChannel(messenger, "earshot_link").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> { connect(call.argument<String>("host") ?: ""); result.success(null) }
                    "disconnect" -> { disconnect(); result.success(null) }
                    "setMode" -> {
                        val mode = call.argument<String>("mode") ?: "phone"
                        thread { send('S', JSONObject().put("audioFrom", mode).toString().toByteArray()) }
                        result.success(null)
                    }
                    "input" -> {
                        queueFrame('I', call.argument<String>("json") ?: "", call.argument<Boolean>("move") == true)
                        result.success(null)
                    }
                    "fast" -> {
                        queueFrame('Q', JSONObject().put("fast", call.argument<Boolean>("on") == true)
                            .put("size", call.argument<String>("size")).toString())
                        result.success(null)
                    }
                    "dark" -> {
                        queueFrame('B', JSONObject().put("dark", call.argument<Boolean>("on") == true).toString())
                        result.success(null)
                    }
                    "room" -> {
                        micWanted = call.argument<Boolean>("mic") == true
                        queueFrame('R', JSONObject().put("camera", call.argument<Boolean>("camera") == true)
                            .put("mic", micWanted).put("n", call.argument<Number>("n"))
                            .put("stops", call.argument<Number>("stops")).toString())
                        if (!micWanted) stopMic()
                        result.success(null)
                    }
                    "muteMic" -> {
                        micMuted = call.argument<Boolean>("on") == true
                        if (micMuted) stopMic()
                        result.success(null)
                    }
                    "askControl" -> result.success(askControl())
                    "position" -> result.success(player?.position() ?: -1L)
                    "stats" -> result.success(player?.stats() ?: "")
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun stopMic() {
        micPlayer?.release()
        micPlayer = null
    }

    private fun emit(method: String, arg: Any?) {
        main.post { channel?.invokeMethod(method, arg) }
    }

    // MARK: control (Earshot takes input only from a phone that proves it holds the key
    // the user allowed on the Mac)

    private fun b64(b: ByteArray) = Base64.encodeToString(b, Base64.NO_WRAP)

    private fun keyFile(mac: InetAddress): File? = keyDir?.let { File(it, "earshot-key-${mac.hostAddress}") }

    private fun savedKey(mac: InetAddress): ByteArray? =
        try { keyFile(mac)?.readBytes()?.takeIf { it.size == 32 } } catch (_: Exception) { null }

    /**
     * True when both ends are Tailscale's (100.64.0.0/10, through its tunnel). Tailscale then
     * encrypts the link and vouches for which computer is on the other end; without it, this
     * link must carry nothing.
     */
    private fun overTailscale(s: Socket): Boolean {
        fun ours(a: InetAddress?): Boolean {
            val b = (a as? Inet4Address)?.address ?: return false
            return b[0].toInt() == 100 && (b[1].toInt() and 0xC0) == 64
        }
        // Phone networks use these addresses too, so the way there has to be the tunnel.
        return ours(s.inetAddress) && ours(s.localAddress) &&
            NetworkInterface.getByInetAddress(s.localAddress)?.name?.startsWith("tun") == true
    }

    /** Asks the Mac to allow this phone. Returns the number the Mac shows too, or null. */
    private fun askControl(): String? {
        val n = nonce ?: return null
        val mac = socket?.inetAddress ?: return null
        // The same key when asked twice, or the Mac could allow one we no longer have.
        val key = savedKey(mac) ?: ByteArray(32).also {
            SecureRandom().nextBytes(it)
            try {
                keyFile(mac)?.writeBytes(it) ?: return null
            } catch (e: Exception) {
                Log.w(TAG, "can't keep the key: ${e.message}")
                return null
            }
        }
        queueFrame('K', JSONObject().put("key", b64(key)).toString())
        val h = MessageDigest.getInstance("SHA-256").digest(key + n)
        return "%06d".format(Locale.ROOT, (ByteBuffer.wrap(h).int.toLong() and 0xFFFFFFFFL) % 1000000)
    }

    private fun prove(nonce: ByteArray, mac: InetAddress, to: DataOutputStream) {
        val key = savedKey(mac)
        val proof = if (key == null) "" else {
            val hmac = Mac.getInstance("HmacSHA256")
            hmac.init(SecretKeySpec(key, "HmacSHA256"))
            hmac.update("earshot-control-1".toByteArray())
            b64(hmac.doFinal(nonce))
        }
        send('C', JSONObject().put("proof", proof).toString().toByteArray(), to)
    }

    private class Frame(val type: Char, val payload: ByteArray, val move: Boolean)

    private val outbox = ArrayDeque<Frame>()
    private var sender: Thread? = null

    /** Sends in order, off the main thread. While the network is stuck, only the last of
     *  several pointer moves in a row is kept. */
    private fun queueFrame(type: Char, json: String, move: Boolean = false) {
        synchronized(outbox) {
            if (socket == null) return
            if (move && outbox.peekLast()?.move == true) outbox.removeLast()
            outbox.addLast(Frame(type, json.toByteArray(), move))
            (outbox as Object).notifyAll()
            if (sender == null) sender = thread(name = "earshot-input", isDaemon = true) {
                while (true) {
                    val f = synchronized(outbox) {
                        while (outbox.isEmpty()) (outbox as Object).wait()
                        outbox.removeFirst()
                    }
                    send(f.type, f.payload)
                }
            }
        }
    }

    /** Keeps a link to Earshot on `h` until disconnect(), reconnecting every 3 s. */
    private fun connect(h: String) {
        if (h.isEmpty() || h == host) return
        disconnect()
        host = h
        try { awake?.acquire() } catch (e: Exception) { Log.w(TAG, "Wi-Fi: ${e.message}") }
        val mine = ++generation
        thread(name = "earshot-link") {
            var tries = 0   // quick at first: the Mac lets us in once the session is logged in
            while (generation == mine) {
                val s = Socket()
                try {
                    s.tcpNoDelay = true
                    s.keepAlive = true
                    s.connect(InetSocketAddress(h, PORT), 3000)
                    // The Mac pings every 2 s, so 6 s of nothing means the link is dead:
                    // input goes RustDesk's way until it's back.
                    s.soTimeout = 6000
                    if (generation != mine) break
                    if (!overTailscale(s)) throw IllegalStateException("not over Tailscale")
                    heardAt = 0
                    socket = s
                    val o = DataOutputStream(s.getOutputStream())
                    out = o
                    startPings(s)
                    readLoop(DataInputStream(s.getInputStream().buffered(64 * 1024)), o, s.inetAddress)
                } catch (e: Exception) {
                    if (generation == mine) Log.d(TAG, "link: ${e.message}")
                } finally {
                    try { s.close() } catch (_: Exception) {}
                    // Only tidy up what is still this connection's (a newer one may have started).
                    if (socket === s) {
                        // What wasn't sent is dropped: a late click could hit something else.
                        synchronized(outbox) {
                            socket = null
                            out = null
                            nonce = null
                            outbox.clear()
                        }
                        player?.release()
                        player = null
                        micWanted = false
                        stopMic()
                        // Only a link that worked: every refused try would count as another loss.
                        // With how long ago the Mac was last heard, sleep included.
                        val at = heardAt
                        if (at != 0L) emit("lost", SystemClock.elapsedRealtime() - at)
                        heardAt = 0
                    }
                }
                if (generation == mine) Thread.sleep(if (tries++ < 15) 700 else 3000)
            }
        }
    }

    /** That screen is closing. A newer one may already have its own link. */
    fun detach(messenger: BinaryMessenger?) {
        if (messenger != null && messenger === screen) disconnect()
    }

    private fun disconnect() {
        host = null
        generation++
        awake?.let { if (it.isHeld) it.release() }
        micWanted = false
        stopMic()
        try { socket?.close() } catch (_: Exception) {}
    }

    /** Tells the Mac every 3 s that the phone is still here, even while nothing plays. */
    private fun startPings(s: Socket) {
        thread(name = "earshot-ping", isDaemon = true) {
            while (socket === s && !s.isClosed) {
                send('P', ByteArray(0))
                try { Thread.sleep(3000) } catch (_: InterruptedException) { break }
            }
        }
    }

    @Synchronized
    private fun send(type: Char, payload: ByteArray, to: DataOutputStream? = out) {
        val o = to ?: return
        try {
            o.writeByte(type.code)
            o.writeInt(payload.size)
            o.write(payload)
            o.flush()
        } catch (_: Exception) {}
    }

    private fun readLoop(input: DataInputStream, output: DataOutputStream, mac: InetAddress) {
        var rate = 24000
        while (true) {
            val type = input.readUnsignedByte().toChar()
            val len = input.readInt()
            if (len < 0 || len > (1 shl 20)) throw IllegalStateException("bad frame $len")
            val payload = ByteArray(len)
            input.readFully(payload)
            // The Mac pings every 2 s: a long gap means the phone slept, and what is read now
            // is old. The link then counts as lost since the last time it was really heard.
            val t = SystemClock.elapsedRealtime()
            if (heardAt != 0L && t - heardAt > 12_000) throw IllegalStateException("the phone slept")
            heardAt = t
            when (type) {
                'H' -> {
                    val j = JSONObject(String(payload))
                    player?.release()
                    rate = j.optInt("rate", 24000)
                    player = Player(rate, rate * 3 / 2)   // 1.5 s: more means we fell behind
                    emit("hello", String(payload))
                    val n = Base64.decode(j.optString("nonce"), Base64.DEFAULT)
                    nonce = n.takeIf { it.isNotEmpty() }
                    if (n.isNotEmpty()) prove(n, mac, output)
                }
                'A' -> {
                    val b = ByteBuffer.wrap(payload)
                    val pos = b.long
                    val pcm = ShortArray((len - 8) / 2)
                    b.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(pcm)
                    player?.push(pos, pcm)
                }
                'L' -> if (micWanted && !micMuted) {
                    val b = ByteBuffer.wrap(payload)
                    val pos = b.long
                    val pcm = ShortArray((len - 8) / 2)
                    b.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(pcm)
                    // Live: rather lose a little than fall behind.
                    val p = micPlayer ?: Player(rate, rate * 6 / 10).also { micPlayer = it }
                    p.push(pos, pcm)
                    // Switched off by the other thread just now.
                    if (!micWanted || micMuted) stopMic()
                }
                'V' -> {
                    send('Y', ByteArray(0), output)
                    emit("picture", payload)
                }
                'R' -> emit("room", String(payload))
                'B' -> emit("dark", String(payload))
                'W' -> emit("word", String(payload))
                'F' -> {
                    player?.flush(JSONObject(String(payload)).optLong("pos", -1))
                    emit("flush", null)
                }
                'M' -> emit("mode", String(payload))
                'Z' -> emit("screen", String(payload))
                'D' -> emit("desktop", String(payload))
                'E' -> emit("reading", String(payload))
                'G' -> {
                    val j = JSONObject(String(payload))
                    // Only a Mac this phone was allowed on gets its taps and typing.
                    if (j.optString("control") == "on" && savedKey(mac) == null) j.put("control", "ask")
                    emit("control", j.toString())
                }
                // 'P': the Mac's keep-alive; nothing to do.
            }
        }
    }

    /**
     * Plays the stream. Starts (and restarts after running dry) only once 250 ms is
     * queued, so short network stalls are absorbed instead of heard.
     */
    private class Player(private val rate: Int, private val maxQueued: Int) {
        private class Chunk(val pos: Long, val pcm: ShortArray)
        private class Mark(val written: Long, val pos: Long)

        private val lock = Object()
        private val queue = ArrayDeque<Chunk>()
        private var queued = 0
        private var flushRequested = false
        @Volatile private var running = true
        private val startAt = rate / 4            // 250 ms head start
        @Volatile private var track = newTrack()
        private var written = 0L
        private val marks = ArrayDeque<Mark>()
        private var rebuffering = true
        private var underruns = 0
        private var ranDry = false
        private var dropped = 0

        private fun newTrack(): AudioTrack {
            val min = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
            return AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                .setAudioFormat(AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(maxOf(min * 2, rate / 5 * 2))
                .build().also { it.play() }
        }

        private val writer: Thread = thread(name = "earshot-play") {
            while (running) {
                var chunk: Chunk? = null
                synchronized(lock) {
                    if (flushRequested) {
                        flushRequested = false
                        resetTrack()
                    }
                    if (rebuffering && queued < startAt) {
                        lock.wait(20)
                    } else if (queue.isEmpty()) {
                        lock.wait(20)
                    } else {
                        rebuffering = false
                        chunk = queue.removeFirst()
                        queued -= chunk!!.pcm.size
                    }
                }
                val c = chunk
                if (c == null) {
                    // Ran dry and the track has played everything: wait for a new head start.
                    if (!rebuffering && head() >= written) {
                        synchronized(lock) { if (queue.isEmpty()) { rebuffering = true; underruns++; ranDry = true } }
                        if (ranDry) { ranDry = false; Log.i(TAG, "ran dry (or reading over): ${stats()}") }
                    }
                    continue
                }
                synchronized(marks) {
                    marks.addLast(Mark(written, c.pos))
                    while (marks.size > 64) marks.removeFirst()
                }
                track.write(c.pcm, 0, c.pcm.size, AudioTrack.WRITE_BLOCKING)
                written += c.pcm.size
            }
            track.release()
        }

        private fun resetTrack() {
            val old = track
            track = newTrack()
            try { old.pause(); old.flush(); old.release() } catch (_: Exception) {}
            written = 0
            synchronized(marks) { marks.clear() }
            rebuffering = true
        }

        private fun head(): Long =
            try { track.playbackHeadPosition.toLong() and 0xFFFFFFFFL } catch (_: Exception) { 0 }

        /** Audio from before the last stop or skip, arriving late, is dropped. */
        private var dropBefore = -1L

        fun push(pos: Long, pcm: ShortArray) {
            synchronized(lock) {
                if (pos + pcm.size <= dropBefore) return
                queue.addLast(Chunk(pos, pcm))
                queued += pcm.size
                // Far behind (the phone was busy, or a long stall): catch up rather than lag.
                while (queued > maxQueued && queue.size > 1) {
                    queued -= queue.removeFirst().pcm.size
                    dropped++
                }
                lock.notifyAll()
            }
        }

        fun flush(pos: Long) {
            synchronized(lock) {
                dropBefore = pos
                queue.clear()
                queued = 0
                flushRequested = true
                lock.notifyAll()
            }
        }

        /** Stream position being heard now, or -1 before anything played. */
        fun position(): Long {
            val h = head()
            synchronized(marks) {
                val m = marks.lastOrNull { it.written <= h } ?: return -1
                return m.pos + (h - m.written)
            }
        }

        fun stats(): String = "queued ${queued * 1000 / rate} ms, underruns $underruns, dropped $dropped"

        fun release() {
            running = false
            synchronized(lock) { lock.notifyAll() }
        }
    }
}
