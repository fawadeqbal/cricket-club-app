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
 * Events "cricket_club/live/events": {type: connecting|live|failed|disconnected|auth|bitrate, ...}
 */
class LiveStreamPlugin(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler, ConnectChecker {

    companion object {
        const val PERMISSION_REQUEST = 7301
        const val MAX_RETRIES = 10
    }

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
        width = call.argument<Int>("width") ?: 1280
        height = call.argument<Int>("height") ?: 720
        val bitrate = call.argument<Int>("bitrate") ?: 3_000_000
        val s = GenericStream(activity, this).apply {
            // Keeps the picture upright whether the phone stands upright or
            // lies sideways on the tripod. The stream itself stays 16:9.
            getGlInterface().autoHandleOrientation = true
            getStreamClient().setReTries(MAX_RETRIES)
        }
        val ok = s.prepareVideo(width, height, bitrate, fps = 30) &&
            s.prepareAudio(44100, true, 128_000, echoCanceler = true, noiseSuppressor = true)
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
        emit("connecting")
        s.startStream(endPoint)
        keepScreenOn(true)
    }

    private fun stopStreaming() {
        stream?.let { if (it.isStreaming) it.stopStream() }
        keepScreenOn(false)
    }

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

    override fun onNewBitrate(bitrate: Long) = emit("bitrate", mapOf("bps" to bitrate))

    override fun onDisconnect() = emit("disconnected")

    override fun onAuthError() {
        main.post { stopStreaming() }
        emit("auth")
    }

    override fun onAuthSuccess() {}
}
