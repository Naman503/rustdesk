package com.carriez.flutter_hbb

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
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

    @Volatile private var host: String? = null
    @Volatile private var socket: Socket? = null
    @Volatile private var out: DataOutputStream? = null
    @Volatile private var player: Player? = null

    fun attach(messenger: BinaryMessenger) {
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
                    "position" -> result.success(player?.position() ?: -1L)
                    "stats" -> result.success(player?.stats() ?: "")
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun emit(method: String, arg: Any?) {
        main.post { channel?.invokeMethod(method, arg) }
    }

    /** Keeps a link to Earshot on `h` until disconnect(), reconnecting every 3 s. */
    private fun connect(h: String) {
        if (h.isEmpty() || h == host) return
        disconnect()
        host = h
        thread(name = "earshot-link") {
            var tries = 0   // quick at first: the Mac lets us in once the session is logged in
            while (host == h) {
                val s = Socket()
                try {
                    s.tcpNoDelay = true
                    s.keepAlive = true
                    s.connect(InetSocketAddress(h, PORT), 3000)
                    // The Mac pings every 2 s, so 10 s of nothing means the link is dead.
                    s.soTimeout = 10000
                    if (host != h) break
                    socket = s
                    out = DataOutputStream(s.getOutputStream())
                    startPings(s)
                    readLoop(DataInputStream(s.getInputStream().buffered(64 * 1024)))
                } catch (e: Exception) {
                    if (host == h) Log.d(TAG, "link: ${e.message}")
                } finally {
                    try { s.close() } catch (_: Exception) {}
                    // Only tidy up what is still this connection's (a newer one may have started).
                    if (socket === s) {
                        socket = null
                        out = null
                        player?.release()
                        player = null
                        emit("state", false)
                    }
                }
                if (host == h) Thread.sleep(if (tries++ < 15) 700 else 3000)
            }
        }
    }

    private fun disconnect() {
        host = null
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
    private fun send(type: Char, payload: ByteArray) {
        val o = out ?: return
        try {
            o.writeByte(type.code)
            o.writeInt(payload.size)
            o.write(payload)
            o.flush()
        } catch (_: Exception) {}
    }

    private fun readLoop(input: DataInputStream) {
        while (true) {
            val type = input.readUnsignedByte().toChar()
            val len = input.readInt()
            if (len < 0 || len > (1 shl 20)) throw IllegalStateException("bad frame $len")
            val payload = ByteArray(len)
            input.readFully(payload)
            when (type) {
                'H' -> {
                    val j = JSONObject(String(payload))
                    player?.release()
                    player = Player(j.optInt("rate", 24000))
                    emit("hello", String(payload))
                }
                'A' -> {
                    val b = ByteBuffer.wrap(payload)
                    val pos = b.long
                    val pcm = ShortArray((len - 8) / 2)
                    b.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(pcm)
                    player?.push(pos, pcm)
                }
                'W' -> emit("word", String(payload))
                'F' -> {
                    player?.flush(JSONObject(String(payload)).optLong("pos", -1))
                    emit("flush", null)
                }
                'M' -> emit("mode", String(payload))
                // 'P': the Mac's keep-alive; nothing to do.
            }
        }
    }

    /**
     * Plays the stream. Starts (and restarts after running dry) only once 250 ms is
     * queued, so short network stalls are absorbed instead of heard.
     */
    private class Player(private val rate: Int) {
        private class Chunk(val pos: Long, val pcm: ShortArray)
        private class Mark(val written: Long, val pos: Long)

        private val lock = Object()
        private val queue = ArrayDeque<Chunk>()
        private var queued = 0
        private var flushRequested = false
        @Volatile private var running = true
        private val startAt = rate / 4            // 250 ms head start
        private val maxQueued = rate * 3 / 2      // 1.5 s: more means we fell behind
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
