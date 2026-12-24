package com.xycz.simple_live_tv

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.TextureView
import android.view.View
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.atomic.AtomicLong

@OptIn(UnstableApi::class)
class ExoLivePlayerManager(
    private val context: Context,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, "simple_live_tv/exo_player")
    private val eventChannel = EventChannel(messenger, "simple_live_tv/exo_player_events")
    private var eventSink: EventChannel.EventSink? = null

    private var player: ExoPlayer? = null
    private var textureView: TextureView? = null

    private val renderedFrames = AtomicLong(0)
    private val droppedFrames = AtomicLong(0)
    private var firstFrameRendered = false
    private var videoWidth = 0
    private var videoHeight = 0
    private var videoFps = 0.0f
    private var active = false

    private val statsRunnable = object : Runnable {
        override fun run() {
            if (!active) return
            emitState()
            mainHandler.postDelayed(this, 500)
        }
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun createPlatformViewFactory(): PlatformViewFactory {
        return object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
            override fun create(ctx: Context, viewId: Int, args: Any?): PlatformView {
                val tv = TextureView(ctx)
                textureView = tv
                player?.setVideoTextureView(tv)
                return object : PlatformView {
                    override fun getView(): View = tv
                    override fun dispose() {
                        if (textureView === tv) {
                            player?.clearVideoTextureView(tv)
                            textureView = null
                        }
                    }
                }
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> {
                val url = call.argument<String>("url")
                val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                if (url.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "Missing url", null)
                    return
                }
                open(url, headers)
                result.success(null)
            }
            "stop" -> {
                stop()
                result.success(null)
            }
            "dispose" -> {
                releasePlayer()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }
        val exo = ExoPlayer.Builder(context).build()
        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                val stateName = when (playbackState) {
                    Player.STATE_IDLE -> "IDLE"
                    Player.STATE_BUFFERING -> "BUFFERING"
                    Player.STATE_READY -> "READY"
                    Player.STATE_ENDED -> "ENDED"
                    else -> playbackState.toString()
                }
                emitLog("state=$stateName")
                emitState()
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                emitState()
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                videoWidth = videoSize.width
                videoHeight = videoSize.height
                emitState()
            }

            override fun onPlayerError(error: PlaybackException) {
                val msg = "${error.errorCodeName}: ${error.message ?: "Playback error"}"
                mainHandler.post {
                    eventSink?.success(mapOf("type" to "error", "message" to msg))
                }
            }
        })
        exo.addAnalyticsListener(object : AnalyticsListener {
            override fun onDroppedVideoFrames(
                eventTime: AnalyticsListener.EventTime,
                droppedCount: Int,
                elapsedMs: Long
            ) {
                droppedFrames.addAndGet(droppedCount.toLong())
            }

            override fun onRenderedFirstFrame(
                eventTime: AnalyticsListener.EventTime,
                output: Any,
                renderTimeMs: Long
            ) {
                firstFrameRendered = true
                emitLog("firstFrameRendered (${videoWidth}x${videoHeight})")
                emitState()
            }

            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long
            ) {
                emitLog("decoder=$decoderName (${initializationDurationMs}ms)")
            }

            override fun onVideoInputFormatChanged(
                eventTime: AnalyticsListener.EventTime,
                format: androidx.media3.common.Format,
                decoderReuseEvaluation: androidx.media3.exoplayer.DecoderReuseEvaluation?
            ) {
                if (format.frameRate > 0) {
                    videoFps = format.frameRate
                }
                emitLog("format=${format.sampleMimeType} ${format.codecs ?: ""} ${format.width}x${format.height}@${format.frameRate}")
            }
        })
        exo.setVideoFrameMetadataListener { _, _, _, _ ->
            renderedFrames.incrementAndGet()
        }
        textureView?.let { exo.setVideoTextureView(it) }
        player = exo
        return exo
    }

    private fun open(url: String, headers: Map<String, String>) {
        val exo = ensurePlayer()
        renderedFrames.set(0)
        droppedFrames.set(0)
        firstFrameRendered = false
        videoWidth = 0
        videoHeight = 0
        videoFps = 0.0f

        val dataSourceFactory = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(8000)
            .setReadTimeoutMs(8000)
        if (headers.isNotEmpty()) {
            dataSourceFactory.setDefaultRequestProperties(headers)
        }

        val mediaItem = MediaItem.fromUri(url)
        val mediaSource = if (url.contains(".m3u8", ignoreCase = true)) {
            HlsMediaSource.Factory(dataSourceFactory)
                .setAllowChunklessPreparation(true)
                .createMediaSource(mediaItem)
        } else {
            DefaultMediaSourceFactory(dataSourceFactory).createMediaSource(mediaItem)
        }

        exo.setMediaSource(mediaSource)
        exo.prepare()
        exo.playWhenReady = true

        if (!active) {
            active = true
            mainHandler.removeCallbacks(statsRunnable)
            mainHandler.postDelayed(statsRunnable, 500)
        }
        emitState()
    }

    private fun stop() {
        active = false
        mainHandler.removeCallbacks(statsRunnable)
        player?.stop()
        player?.clearMediaItems()
        firstFrameRendered = false
    }

    private fun releasePlayer() {
        active = false
        mainHandler.removeCallbacks(statsRunnable)
        player?.release()
        player = null
        firstFrameRendered = false
    }

    private fun emitState() {
        val exo = player ?: return
        val payload = mapOf(
            "type" to "state",
            "isPlaying" to exo.isPlaying,
            "isBuffering" to (exo.playbackState == Player.STATE_BUFFERING),
            "firstFrameRendered" to firstFrameRendered,
            "renderedFrames" to renderedFrames.get(),
            "droppedFrames" to droppedFrames.get(),
            "width" to videoWidth,
            "height" to videoHeight,
            "fps" to videoFps.toDouble(),
            "positionMs" to exo.currentPosition
        )
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    private fun emitLog(message: String) {
        mainHandler.post {
            eventSink?.success(mapOf("type" to "log", "message" to message))
        }
    }
}
