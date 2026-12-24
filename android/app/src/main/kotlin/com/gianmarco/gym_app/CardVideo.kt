package com.gianmarco.gym_app

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer

/** MP4 H.264 1080x1920 a 30 fps da fotogrammi RGBA, centrati sul fondo scuro dell'app. Senza audio. */
class CardVideo(path: String) {
    private val w = 1080
    private val h = 1920
    private val fps = 30
    private val codec = MediaCodec.createEncoderByType("video/avc")
    private val muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val info = MediaCodec.BufferInfo()
    private val luma = ByteArray(w * h)
    private val cb = ByteArray(w * h / 4)
    private val cr = ByteArray(w * h / 4)
    private var track = -1
    private var frames = 0L

    init {
        try {
            codec.configure(MediaFormat.createVideoFormat("video/avc", w, h).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
                setInteger(MediaFormat.KEY_BIT_RATE, 8_000_000)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
                setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
                setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
            }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
        } catch (e: Exception) {
            release()
            throw e
        }
    }

    /** [rgba] premoltiplicato, iw x ih; resta a video per [ticks] fotogrammi. */
    fun add(rgba: ByteArray, iw: Int, ih: Int, ticks: Int) {
        toYuv(rgba, iw, ih)
        repeat(ticks) {
            val i = input()
            val image = codec.getInputImage(i)!!
            put(image.planes[0], luma, w, h)
            put(image.planes[1], cb, w / 2, h / 2)
            put(image.planes[2], cr, w / 2, h / 2)
            codec.queueInputBuffer(i, 0, w * h * 3 / 2, frames++ * 1_000_000 / fps, 0)
            drain(false)
        }
    }

    fun finish() {
        try {
            codec.queueInputBuffer(input(), 0, 0, frames * 1_000_000 / fps, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            drain(true)
            muxer.stop()
        } finally {
            release()
        }
    }

    fun release() {
        try { codec.release() } catch (_: Exception) {}
        try { muxer.release() } catch (_: Exception) {}
    }

    private fun input(): Int {
        repeat(500) {
            val i = codec.dequeueInputBuffer(10_000)
            if (i >= 0) return i
            drain(false)
        }
        throw IllegalStateException("codificatore bloccato")
    }

    private fun drain(end: Boolean) {
        var idle = 0
        while (true) {
            val i = codec.dequeueOutputBuffer(info, if (end) 10_000 else 0)
            if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                track = muxer.addTrack(codec.outputFormat)
                muxer.start()
            } else if (i >= 0) {
                if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    muxer.writeSampleData(track, codec.getOutputBuffer(i)!!, info)
                }
                codec.releaseOutputBuffer(i, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            } else if (i == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (!end) return
                if (++idle > 500) throw IllegalStateException("codificatore bloccato")
            }
        }
    }

    private fun put(p: android.media.Image.Plane, src: ByteArray, pw: Int, ph: Int) {
        val b = p.buffer
        val base = b.position()
        val step = p.pixelStride
        if (step == 1) {
            for (y in 0 until ph) {
                b.position(base + y * p.rowStride)
                b.put(src, y * pw, pw)
            }
            return
        }
        // piani intrecciati (NV12): si riscrive la riga tenendo i byte dell'altro piano
        val row = ByteArray((pw - 1) * step + 1)
        for (y in 0 until ph) {
            b.position(base + y * p.rowStride)
            b.get(row)
            for (x in 0 until pw) row[x * step] = src[y * pw + x]
            b.position(base + y * p.rowStride)
            b.put(row)
        }
    }

    // BT.709, intervallo limitato
    private fun toYuv(rgba: ByteArray, iw: Int, ih: Int) {
        val ox = (w - iw) / 2
        val oy = (h - ih) / 2
        for (y in 0 until h) for (x in 0 until w) {
            var r = 14
            var g = 14
            var b = 16
            val sx = x - ox
            val sy = y - oy
            if (sx in 0 until iw && sy in 0 until ih) {
                val k = (sy * iw + sx) * 4
                val rest = 255 - (rgba[k + 3].toInt() and 255)
                r = (rgba[k].toInt() and 255) + r * rest / 255
                g = (rgba[k + 1].toInt() and 255) + g * rest / 255
                b = (rgba[k + 2].toInt() and 255) + b * rest / 255
            }
            luma[y * w + x] = (((47 * r + 157 * g + 16 * b + 128) shr 8) + 16).toByte()
            if (x and 1 == 0 && y and 1 == 0) {
                val c = y / 2 * (w / 2) + x / 2
                cb[c] = (((-26 * r - 86 * g + 112 * b + 128) shr 8) + 128).toByte()
                cr[c] = (((112 * r - 102 * g - 10 * b + 128) shr 8) + 128).toByte()
            }
        }
    }
}
