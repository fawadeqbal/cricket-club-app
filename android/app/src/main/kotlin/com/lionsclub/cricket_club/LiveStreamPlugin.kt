package com.lionsclub.cricket_club

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import com.pedro.common.ConnectChecker
import com.pedro.encoder.input.gl.render.filters.`object`.ImageObjectFilterRender
import com.pedro.encoder.input.sources.audio.MicrophoneSource
import com.pedro.encoder.input.sources.video.Camera2Source
import com.pedro.library.generic.GenericStream
import com.pedro.library.util.BitrateAdapter
import com.pedro.library.util.FpsListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/**
 * Camera + microphone to Facebook Live over RTMPS, with the score strip drawn
 * into every frame. The strip comes from Flutter as a transparent PNG the size
 * of the video and is applied as a full-frame image filter, so the preview in
 * the app and what viewers see are the same picture.
 *
 * Channel "cricket_club/live":
 *   permissions()                       -> bool (asks for camera + mic)
 *   open({width, height, bitrate})      -> textureId (starts the preview)
 *   close()                             -> stops stream and preview
 *   start({url})                        -> connects and streams
 *   stop()                              -> stops streaming, keeps preview
 *   overlay({png})                      -> new strip image (null clears it)
 *   switchCamera(), mute({muted})
 * Events "cricket_club/live/events":
 *   {type: connecting|live|reconnecting|failed|auth|bitrate|quality, ...}
 *
 * Staying on air: getting frames to Facebook is the goal.
 *  - Once the stream has been live, a drop is never final: RootEncoder retries
 *    first, and if it gives up (or the connection goes quiet) the stream is
 *    restarted with a growing pause (3 s .. 30 s) until the scorer presses stop.
 *    Facebook keeps the same live video open while it reconnects.
 *  - If the very first connection keeps failing (wrong or expired key), it
 *    stops after MAX_RETRIES and says why.
 *
 * Auto quality:
 *  1. The video bitrate follows what the network actually carries (RootEncoder's
 *     BitrateAdapter, every ~5 s): down 20% when frames back up, up 20% when
 *     they flow, never above the level's maximum or below its floor.
 *  2. If the bitrate sits at the floor and frames still back up, the picture
 *     steps down a size (1080p -> 720p -> 480p -> 360p). This restarts the
 *     encoder, a 1-2 s gap. (Low camera fps is not used: cameras slow down in
 *     dim light, which is not a network problem.)
 *  3. When the network has been good for a while it steps back up, never past
 *     the size the scorer picked.
 *
 * All state below is touched on the main thread only; RootEncoder's callbacks
 * come from its own threads and are posted to the main thread first.
 */
class LiveStreamPlugin(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler, ConnectChecker {

    companion object {
        const val PERMISSION_REQUEST = 7301
        const val MAX_RETRIES = 10

        /** Picture sizes from best to smallest, with their top video bitrate. */
        val LADDER = listOf(
            Level(1920, 1080, 4_500_000),
            Level(1280, 720, 2_500_000),
            Level(848, 480, 1_200_000),
            Level(640, 360, 700_000),
        )
        const val FLOOR = 0.35 // lowest bitrate in a level, as a share of its top
        const val DOWN_AFTER_MS = 12_000L // struggling this long at the floor -> smaller picture
        const val UP_AFTER_MS = 90_000L // good this long -> bigger picture again
        const val MIN_GAP_MS = 45_000L // between two size changes
        const val QUIET_MS = 10_000L // not connected and nothing pending this long -> restart
        const val STUCK_RETRY_MS = 30_000L // a library retry that never reports back
    }

    data class Level(val width: Int, val height: Int, val bitrate: Int)

    private val main = Handler(Looper.getMainLooper())
    private val methods = MethodChannel(messenger, "cricket_club/live")
    private var events: EventChannel.EventSink? = null

    private var stream: GenericStream? = null
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var overlay = ImageObjectFilterRender()
    private var overlayAdded = false
    private var overlayBitmap: Bitmap? = null
    private var width = 1280
    private var height = 720
    private var url: String? = null

    // Connection state
    private var wantLive = false // the scorer pressed Go live and not stop
    private var connected = false
    private var everConnected = false // live at least once since Go live
    private var retryPending = false // RootEncoder is retrying
    private var retryStartedAt = 0L
    private var restartPending = false // our own restart is scheduled
    private var lastAttemptAt = 0L
    private var attempts = 0
    private var lastReason = ""
    private var dropShown = false // told Flutter about the current drop
    private var lastBitrateAt = 0L // bitrate reports come about once a second while sending

    // Auto quality state
    private var topLevel = 1 // the size the scorer picked (index in LADDER)
    private var level = 1 // the size streaming now
    private var target = 0 // video bitrate the encoder is set to now
    private var adapterTop = 0 // top bitrate of the level picked by the scorer
    private var fps = 30
    private var badSince = 0L
    private var goodSince = 0L
    private var lastSwitch = 0L
    private var switching = false
    private val adapter = BitrateAdapter { bps -> main.post { onAdapted(bps) } }
    private val tick = object : Runnable {
        override fun run() {
            supervise()
            watchQuality()
            main.postDelayed(this, 1000)
        }
    }
    private var pendingPermission: MethodChannel.Result? = null

    init {
        methods.setMethodCallHandler(this)
        EventChannel(messenger, "cricket_club/live/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                events = sink
            }

            override fun onCancel(arguments: Any?) {
                events = null
            }
        })
    }

    private fun emit(type: String, extra: Map<String, Any?> = emptyMap()) {
        main.post { events?.success(mapOf("type" to type) + extra) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "permissions" -> askPermissions(result)
                "open" -> result.success(open(call))
                "close" -> {
                    close(); result.success(null)
                }
                "start" -> {
                    start(call.argument<String>("url")!!); result.success(null)
                }
                "stop" -> {
                    stopStreaming(); result.success(null)
                }
                "overlay" -> {
                    setOverlay(call.argument<ByteArray>("png")); result.success(null)
                }
                "switchCamera" -> {
                    (stream?.videoSource as? Camera2Source)?.switchCamera(); result.success(null)
                }
                "mute" -> {
                    val mic = stream?.audioSource as? MicrophoneSource
                    if (call.argument<Boolean>("muted") == true) mic?.mute() else mic?.unMute()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("live", e.message ?: e.toString(), null)
        }
    }

    // ------------------------------------------------------------ permissions

    private val needed = arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)

    private fun granted() = needed.all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun askPermissions(result: MethodChannel.Result) {
        if (granted()) {
            result.success(true); return
        }
        pendingPermission = result
        activity.requestPermissions(needed, PERMISSION_REQUEST)
    }

    fun onPermissionsResult(requestCode: Int) {
        if (requestCode != PERMISSION_REQUEST) return
        pendingPermission?.success(granted())
        pendingPermission = null
    }

    // ---------------------------------------------------------------- preview

    private fun open(call: MethodCall): Long {
        close()
        val askH = call.argument<Int>("height") ?: 720
        topLevel = LADDER.indexOfFirst { it.height <= askH }.let { if (it < 0) LADDER.size - 1 else it }
        level = topLevel
        val lv = LADDER[level]
        width = lv.width
        height = lv.height
        val bitrate = call.argument<Int>("bitrate")?.coerceAtMost(lv.bitrate) ?: lv.bitrate
        target = bitrate
        adapterTop = bitrate
        val s = GenericStream(activity, this).apply {
            // Keeps the picture upright whether the phone stands upright or
            // lies sideways on the tripod. The stream itself stays 16:9.
            getGlInterface().autoHandleOrientation = true
            getStreamClient().setReTries(MAX_RETRIES)
        }
        s.setFpsListener(object : FpsListener.Callback {
            override fun onFps(fps: Int) {
                main.post { this@LiveStreamPlugin.fps = fps }
            }
        })
        val ok = s.prepareVideo(width, height, bitrate, fps = 30) &&
            s.prepareAudio(44100, true, 96_000, echoCanceler = true, noiseSuppressor = true)
        if (!ok) {
            s.release()
            throw IllegalStateException("This phone can't record video at ${width}x$height")
        }
        stream = s
        overlayAdded = false
        overlayBitmap = null

        val p = textures.createSurfaceProducer()
        p.setSize(width, height)
        p.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() {
                val st = stream ?: return
                if (!st.isOnPreview) startPreview(st)
            }

            override fun onSurfaceCleanup() {
                val st = stream ?: return
                if (st.isOnPreview) st.stopPreview()
            }
        })
        producer = p
        startPreview(s)
        return p.id()
    }

    /** Starts the preview; if that restarted the GL pipeline, puts the strip back. */
    private fun startPreview(s: GenericStream) {
        val p = producer ?: return
        val glWasRunning = s.getGlInterface().isRunning
        s.startPreview(p.surface, width, height)
        if (!glWasRunning) reattachOverlay(s)
    }

    private fun close() {
        wantLive = false
        main.removeCallbacks(tick)
        stream?.let {
            if (it.isStreaming) it.stopStream()
            if (it.isOnPreview) it.stopPreview()
            it.release()
        }
        stream = null
        producer?.release()
        producer = null
        overlayAdded = false
        overlayBitmap = null
        keepScreenOn(false)
    }

    // ----------------------------------------------------------------- stream

    private fun start(endPoint: String) {
        val s = stream ?: throw IllegalStateException("Open the camera first")
        if (s.isStreaming) return
        url = endPoint
        wantLive = true
        connected = false
        everConnected = false
        retryPending = false
        restartPending = false
        attempts = 0
        badSince = 0L
        goodSince = 0L
        lastSwitch = System.currentTimeMillis()
        target = maxFor(level) // the encoder restarts at its prepared bitrate
        adapter.setMaxBitrate(target)
        s.getStreamClient().setReTries(MAX_RETRIES)
        emit("connecting")
        lastAttemptAt = System.currentTimeMillis()
        s.startStream(endPoint)
        keepScreenOn(true)
        main.removeCallbacks(tick)
        main.post(tick)
        emitQuality()
    }

    private fun stopStreaming() {
        wantLive = false
        restartPending = false
        retryPending = false
        main.removeCallbacks(tick)
        stream?.let { if (it.isStreaming) it.stopStream() }
        keepScreenOn(false)
    }

    // ------------------------------------------------------------ staying on air

    /** Once a second while the scorer wants to be live. */
    private fun supervise() {
        val now = System.currentTimeMillis()
        // Frames still going out: a late "disconnected" from an earlier stop
        // must not make a healthy stream restart.
        if (!connected && wantLive && !restartPending && now - lastBitrateAt < 4_000L) connected = true
        if (!wantLive || connected || switching || restartPending) return
        if (everConnected && !retryPending && !dropShown) {
            dropShown = true
            emit("reconnecting", mapOf("reason" to lastReason.ifEmpty { "Connection lost" }, "attempt" to attempts, "max" to 0))
        }
        if (retryPending) {
            if (now - retryStartedAt < STUCK_RETRY_MS) return
            retryPending = false // the library went quiet; take over
        }
        if (now - lastAttemptAt >= QUIET_MS) restart(lastReason.ifEmpty { "No answer from Facebook" })
    }

    /**
     * Stops and starts the stream again after a pause that grows with each try.
     * The camera preview and the strip stay as they are.
     */
    private fun restart(reason: String) {
        val s = stream ?: return
        val endPoint = url ?: return
        if (!wantLive) return
        attempts++
        restartPending = true
        retryPending = false
        connected = false
        lastBitrateAt = 0L
        val pause = (3_000L * attempts).coerceAtMost(30_000L)
        dropShown = true
        emit("reconnecting", mapOf("reason" to reason, "attempt" to attempts, "max" to 0))
        try {
            if (s.isStreaming) s.stopStream()
        } catch (e: Exception) {
            lastReason = e.message ?: reason
        }
        lastAttemptAt = System.currentTimeMillis() + pause
        main.postDelayed({
            restartPending = false
            if (!wantLive || stream !== s) return@postDelayed
            try {
                if (!s.isStreaming) {
                    s.getStreamClient().setReTries(MAX_RETRIES)
                    adapter.setMaxBitrate(maxFor(level))
                    target = maxFor(level)
                    lastAttemptAt = System.currentTimeMillis()
                    s.startStream(endPoint)
                    emitQuality()
                }
            } catch (e: Exception) {
                lastReason = e.message ?: e.toString()
                lastAttemptAt = System.currentTimeMillis()
            }
        }, pause)
    }

    private fun handleFailed(reason: String) {
        connected = false
        lastBitrateAt = 0L
        lastReason = reason
        if (!wantLive || switching) return
        val s = stream ?: return
        if (restartPending) return
        if (s.getStreamClient().reTry(5000, reason, null)) {
            retryPending = true
            retryStartedAt = System.currentTimeMillis()
            attempts++
            emit("reconnecting", mapOf("reason" to reason, "attempt" to attempts, "max" to if (everConnected) 0 else MAX_RETRIES))
        } else if (everConnected) {
            // It was on air: never give up while the scorer wants to be live.
            restart(reason)
        } else {
            // Never got on air: most likely the stream key. Stop and say why.
            stopStreaming()
            emit("failed", mapOf("reason" to reason))
        }
    }

    // ----------------------------------------------------------- auto quality

    private fun maxFor(l: Int) = if (l == topLevel) adapterTop else LADDER[l].bitrate

    /** BitrateAdapter's new bitrate, kept inside the level's range. */
    private fun onAdapted(bps: Int) {
        if (!connected || switching) return
        val top = maxFor(level)
        val v = bps.coerceIn((top * FLOOR).toInt(), top)
        if (v == target) return
        target = v
        stream?.setVideoBitrateOnFly(v)
        emitQuality()
    }

    /** Once a second while streaming: change picture size if the network needs it. */
    private fun watchQuality() {
        val s = stream ?: return
        if (!s.isStreaming || !connected || switching || restartPending) return
        val now = System.currentTimeMillis()
        val top = maxFor(level)
        val congested = s.getStreamClient().hasCongestion()
        val atFloor = target <= top * FLOOR * 1.05
        if (atFloor && congested) {
            goodSince = 0L
            if (badSince == 0L) badSince = now
            if (now - badSince >= DOWN_AFTER_MS && now - lastSwitch >= MIN_GAP_MS && level < LADDER.size - 1) {
                changeLevel(level + 1)
            }
        } else {
            badSince = 0L
            val good = !congested && target >= top * 0.95
            if (!good) {
                goodSince = 0L
            } else {
                if (goodSince == 0L) goodSince = now
                if (now - goodSince >= UP_AFTER_MS && now - lastSwitch >= MIN_GAP_MS && level > topLevel) {
                    changeLevel(level - 1)
                }
            }
        }
    }

    /**
     * Restarts the encoder at another picture size, then reconnects after a
     * short pause so the old connection is fully closed first.
     */
    private fun changeLevel(to: Int) {
        val s = stream ?: return
        val endPoint = url ?: return
        switching = true
        try {
            val lv = LADDER[to]
            if (s.isStreaming) s.stopStream()
            if (s.isOnPreview) s.stopPreview()
            level = to
            width = lv.width
            height = lv.height
            target = maxFor(to)
            if (!s.prepareVideo(width, height, target, fps = 30)) throw IllegalStateException("prepare")
            producer?.setSize(width, height)
            startPreview(s) // GL restarted: puts the strip back
            adapter.setMaxBitrate(target)
        } catch (e: Exception) {
            lastReason = "Couldn't change picture size: ${e.message}"
        } finally {
            lastSwitch = System.currentTimeMillis()
            badSince = 0L
            goodSince = 0L
            switching = false
            connected = false
            lastBitrateAt = 0L
            restartPending = true
            lastAttemptAt = System.currentTimeMillis() + 1500
            emitQuality()
        }
        main.postDelayed({
            restartPending = false
            if (!wantLive || stream !== s) return@postDelayed
            try {
                if (!s.isStreaming) {
                    lastAttemptAt = System.currentTimeMillis()
                    s.startStream(endPoint)
                }
            } catch (e: Exception) {
                lastReason = e.message ?: e.toString()
            }
        }, 1500)
    }

    private fun emitQuality() = emit(
        "quality",
        mapOf(
            "height" to height,
            "topHeight" to LADDER[topLevel].height,
            "target" to target,
            "max" to maxFor(level),
            "fps" to fps,
        ),
    )

    // ------------------------------------------------------------------ strip

    private fun setOverlay(png: ByteArray?) {
        val s = stream ?: return
        if (png == null) {
            overlayBitmap = null
            if (overlayAdded) {
                s.getGlInterface().removeFilter(overlay)
                overlayAdded = false
            }
            return
        }
        val bmp = BitmapFactory.decodeByteArray(png, 0, png.size) ?: return
        overlayBitmap = bmp
        overlay.setImage(bmp)
        if (!overlayAdded) addOverlayFilter(s)
    }

    /**
     * The GL pipeline drops its filters when it stops (after the preview went
     * away, or a picture size change). Add the strip again with a fresh filter.
     */
    private fun reattachOverlay(s: GenericStream) {
        overlayAdded = false
        val bmp = overlayBitmap ?: return
        overlay = ImageObjectFilterRender()
        overlay.setImage(bmp)
        addOverlayFilter(s)
    }

    private fun addOverlayFilter(s: GenericStream) {
        // Full frame: the PNG is the size of the video.
        overlay.setScale(100f, 100f)
        overlay.setPosition(0f, 0f)
        s.getGlInterface().addFilter(overlay)
        overlayAdded = true
    }

    private fun keepScreenOn(on: Boolean) = main.post {
        if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    fun dispose() {
        close()
        methods.setMethodCallHandler(null)
    }

    // --------------------------------------------------------- ConnectChecker
    // Called on RootEncoder's threads: hand everything to the main thread.

    override fun onConnectionStarted(url: String) {
        main.post { if (wantLive && !everConnected) emit("connecting") }
    }

    override fun onConnectionSuccess() {
        main.post {
            connected = true
            everConnected = true
            dropShown = false
            retryPending = false
            attempts = 0
            lastReason = ""
            stream?.getStreamClient()?.setReTries(MAX_RETRIES)
            emit("live")
        }
    }

    override fun onConnectionFailed(reason: String) {
        main.post { handleFailed(reason) }
    }

    override fun onNewBitrate(bitrate: Long) {
        main.post {
            val s = stream
            if (bitrate > 0) lastBitrateAt = System.currentTimeMillis()
            if (s != null && connected && !switching) adapter.adaptBitrate(bitrate, s.getStreamClient().hasCongestion())
            emit("bitrate", mapOf("bps" to bitrate))
        }
    }

    override fun onDisconnect() {
        // Also called when we stop or restart on purpose; the supervisor
        // decides whether a real drop needs a restart.
        main.post { connected = false }
    }

    override fun onAuthError() {
        main.post {
            stopStreaming()
            emit("auth")
        }
    }

    override fun onAuthSuccess() {}
}
