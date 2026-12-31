package com.snippet

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * A video's first frame and its length, read by the system's own media
 * reader straight from its address. The reader asks for byte ranges, so it
 * fetches the file's index and the first picture, not the whole video.
 */
object VideoStill {
    private val work = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "snippet/video_still").setMethodCallHandler { call, result ->
            if (call.method != "still") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val url = call.argument<String>("url")
            val width = call.argument<Int>("width") ?: 640
            if (url == null) {
                result.success(null)
                return@setMethodCallHandler
            }
            work.execute {
                val answer = read(url, width)
                main.post { result.success(answer) }
            }
        }
    }

    private fun read(url: String, width: Int): HashMap<String, Any>? {
        val reader = MediaMetadataRetriever()
        return try {
            reader.setDataSource(url, HashMap<String, String>())
            val ms = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            val w = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 0
            val h = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 0
            val frame: Bitmap? = if (Build.VERSION.SDK_INT >= 27 && w > 0 && h > 0) {
                val dw = minOf(width, w)
                reader.getScaledFrameAtTime(
                    0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, dw, dw * h / w)
            } else {
                reader.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            }
            if (frame == null) return null
            val out = ByteArrayOutputStream()
            frame.compress(Bitmap.CompressFormat.JPEG, 82, out)
            hashMapOf("jpeg" to out.toByteArray(), "ms" to ms)
        } catch (_: Throwable) {
            null
        } finally {
            try {
                reader.release()
            } catch (_: Throwable) {
            }
        }
    }
}
