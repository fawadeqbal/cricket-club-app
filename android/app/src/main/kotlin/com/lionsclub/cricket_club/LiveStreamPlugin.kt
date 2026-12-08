package com.lionsclub.cricket_club

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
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
 * Events "cricket_club/live/events": {type: connecting|live|failed|disconnected|auth|bitrate|quality, ...}
 *
 * Auto quality: getting frames to Facebook matters more than sharpness.
 *  1. The video bitrate follows what the network actually carries (RootEncoder's
 *     BitrateAdapter, every ~5 s): down 20% when frames back up, up 20% when
 *     they flow, never above the level's maximum or below its floor.
 *  2. If the bitrate sits at the floor and frames still back up, or the phone
 *     can't keep up (encoder fps stays low), the picture steps down a size
 *     (1080p -> 720p -> 480p -> 360p). This restarts the encoder, a 1-2 s gap.
 *  3. When the network has been good for a while it steps back up, never past
 *     the size the scorer picked.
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
        const val LOW_FPS = 18
    }

    data class Level(val width: Int, val height: Int, val bitrate: Int)

    private val main = Handler(Looper.getMainLooper())
    private val methods = MethodChannel(messenger, "cricket_club/live")
    private var events: EventChannel.EventSink? = null

    private var stream: GenericStream? = null
    private var producer: TextureRegistry.SurfaceProducer? = null
    private val overlay = ImageObjectFilterRender()
    private var overlayAdded = false
    private var width = 1280
    private var height = 720
    private var url: String? = null
    private var attempts = 0

    // Auto quality state
    private var topLevel = 1 // the size the scorer picked (index in LADDER)
    private var level = 1 // the size streaming now
    private var target = 0 // video bitrate the encoder is set to now
    private var fps = 30
    private var badSince = 0L
    private var goodSince = 0L
    private var lastSwitch = 0L
    private var switching = false
    private val adapter = BitrateAdapter { bps -> onAdapted(bps) }
    private val tick = object : Runnable {
        override fun run() {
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
                this@LiveStreamPlugin.fps = fps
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

        val p = textures.createSurfaceProducer()
        p.setSize(width, height)
        p.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() {
                val st = stream ?: return
                if (!st.isOnPreview) st.startPreview(p.surface, width, height)
            }

            override fun onSurfaceCleanup() {
                val st = stream ?: return
                if (st.isOnPreview) st.stopPreview()
            }
        })
        producer = p
        s.startPreview(p.surface, width, height)
        return p.id()
    }

    private fun close() {
        main.removeCallbacks(tick)
        stream?.let {
            if (it.isStreaming) it.stopStream()
            if (it.isOnPreview) it.stopPreview()
            it.release()
        }
        stream = null
        producer?.release()
        producer = null
        keepScreenOn(false)
    }

    // ----------------------------------------------------------------- stream

    private fun start(endPoint: String) {
        val s = stream ?: throw IllegalStateException("Open the camera first")
        if (s.isStreaming) return
        url = endPoint
        attempts = 0
        badSince = 0L
        goodSince = 0L
        lastSwitch = System.currentTimeMillis()
        target = maxFor(level) // the encoder restarts at its prepared bitrate
        adapter.setMaxBitrate(target)
        emit("connecting")
        s.startStream(endPoint)
        keepScreenOn(true)
        main.removeCallbacks(tick)
        main.post(tick)
        emitQuality()
    }

    private fun stopStreaming() {
        main.removeCallbacks(tick)
        stream?.let { if (it.isStreaming) it.stopStream() }
        keepScreenOn(false)
    }

    // ----------------------------------------------------------- auto quality

    private fun maxFor(l: Int) = if (l == topLevel) adapterTop else LADDER[l].bitrate
    private var adapterTop = 0 // top bitrate of the level picked by the scorer

    /** BitrateAdapter's new bitrate, kept inside the level's range. */
    private fun onAdapted(bps: Int) {
        val top = maxFor(level)
        val v = bps.coerceIn((top * FLOOR).toInt(), top)
        if (v == target) return
        target = v
        stream?.setVideoBitrateOnFly(v)
        emitQuality()
    }

    /** Once a second while streaming: change picture size if needed. */
    private fun watchQuality() {
        val s = stream ?: return
        if (!s.isStreaming || switching) return
        val now = System.currentTimeMillis()
        val top = maxFor(level)
        val congested = s.getStreamClient().hasCongestion()
        val atFloor = target <= top * FLOOR * 1.05
        val slowPhone = fps in 1 until LOW_FPS
        if ((atFloor && congested) || slowPhone) {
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

    /** Restarts the encoder at another picture size and reconnects. */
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
            producer?.let {
                it.setSize(width, height)
                s.startPreview(it.surface, width, height)
            }
            adapter.setMaxBitrate(target)
            s.startStream(endPoint)
        } catch (e: Exception) {
            emit("failed", mapOf("reason" to "Couldn't change picture size: ${e.message}"))
        } finally {
            lastSwitch = System.currentTimeMillis()
            badSince = 0L
            goodSince = 0L
            switching = false
            emitQuality()
        }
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

    private fun setOverlay(png: ByteArray?) {
        val s = stream ?: return
        if (png == null) {
            if (overlayAdded) {
                s.getGlInterface().removeFilter(overlay)
                overlayAdded = false
            }
            return
        }
        val bmp = BitmapFactory.decodeByteArray(png, 0, png.size) ?: return
        overlay.setImage(bmp)
        if (!overlayAdded) {
            // Full frame: the PNG is already the size of the video.
            overlay.setScale(100f, 100f)
            overlay.setPosition(0f, 0f)
            s.getGlInterface().addFilter(overlay)
            overlayAdded = true
        }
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

    override fun onConnectionStarted(url: String) = emit("connecting")

    override fun onConnectionSuccess() {
        attempts = 0
        emit("live")
    }

    override fun onConnectionFailed(reason: String) {
        val s = stream
        if (s != null && s.getStreamClient().reTry(5000, reason, null)) {
            attempts++
            emit("reconnecting", mapOf("reason" to reason, "attempt" to attempts, "max" to MAX_RETRIES))
        } else {
            main.post { stopStreaming() }
            emit("failed", mapOf("reason" to reason))
        }
    }

    override fun onNewBitrate(bitrate: Long) {
        val s = stream
        if (s != null && !switching) adapter.adaptBitrate(bitrate, s.getStreamClient().hasCongestion())
        emit("bitrate", mapOf("bps" to bitrate))
    }

    override fun onDisconnect() {
        // Our own size change stops and restarts the stream; that's not a drop.
        if (!switching) emit("disconnected")
    }

    override fun onAuthError() {
        main.post { stopStreaming() }
        emit("auth")
    }

    override fun onAuthSuccess() {}
}
