package com.codeview.codeview

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer

/** Encoded bytes; [end] marks the last ones of the stream. */
class FlacOutput(val bytes: ByteArray, val end: Boolean)

/** The few steps of a codec [FlacEncoder] needs (MediaCodec in the app). */
interface FlacCodec {
    /** An empty input buffer, or null when none got free in [waitMs]. */
    fun nextInput(waitMs: Long): ByteBuffer?

    /** Hands the buffer from [nextInput] over, [length] bytes filled. */
    fun queueInput(length: Int, positionUs: Long, end: Boolean)

    /** The next encoded bytes, or null when none came in [waitMs]. */
    fun nextOutput(waitMs: Long): FlacOutput?

    fun release()
}

/** PCM (16 kHz, 16 bit, mono) in, FLAC out through [onFlac], header first. */
class FlacEncoder(
    private val codec: FlacCodec,
    private val now: () -> Long = { System.nanoTime() / 1_000_000 },
    private val onFlac: (ByteArray) -> Unit,
) {
    companion object {
        const val STEP_MS = 10L
        const val FEED_LIMIT_MS = 2_000L
        const val FINISH_LIMIT_MS = 500L
    }

    private var fedBytes = 0L

    /** Encodes [size] bytes of [pcm], in pieces the codec has room for. */
    fun feed(pcm: ByteArray, size: Int) {
        var done = 0
        while (done < size) {
            val room = freeInput(FEED_LIMIT_MS) ?: throw IOException("the encoder is stuck")
            val length = minOf(room.remaining(), size - done)
            room.put(pcm, done, length)
            codec.queueInput(length, positionUs(), end = false)
            done += length
            fedBytes += length
            drain(0)
        }
    }

    /** Ends the stream and waits (briefly) for its last frames. */
    fun finish() {
        if (freeInput(FINISH_LIMIT_MS) == null) return
        codec.queueInput(0, positionUs(), end = true)
        val deadline = now() + FINISH_LIMIT_MS
        while (!drain(STEP_MS) && now() < deadline) {
            // The last frames are still being encoded.
        }
    }

    fun release() = codec.release()

    /** A free input buffer; output is taken meanwhile so that one gets free. */
    private fun freeInput(limitMs: Long): ByteBuffer? {
        val deadline = now() + limitMs
        while (true) {
            codec.nextInput(STEP_MS)?.let { return it }
            drain(0)
            if (now() >= deadline) return null
        }
    }

    /** Hands out what is encoded so far; true once the stream has ended. */
    private fun drain(waitMs: Long): Boolean {
        while (true) {
            val output = codec.nextOutput(waitMs) ?: return false
            if (output.bytes.isNotEmpty()) onFlac(output.bytes)
            if (output.end) return true
        }
    }

    private fun positionUs() = fedBytes / 2 * 1_000_000 / GoogleSpeechApi.SAMPLE_RATE
}

/**
 * About 0.6 s of encoded silence without the stream header, appended to a
 * preview clip (the service finishes the last word only when silence follows
 * it). Encoded once per app run, by the first preview.
 */
class FlacSilence(private val codec: () -> FlacCodec) {
    companion object {
        const val PCM_BYTES = GoogleSpeechApi.SAMPLE_RATE * 6 / 10 * 2

        /** True for the stream header (it starts with "fLaC"). */
        fun isHeader(bytes: ByteArray): Boolean =
            bytes.size >= 4 && String(bytes, 0, 4, Charsets.ISO_8859_1) == "fLaC"
    }

    private var frames: ByteArray? = null

    /** The frames; empty when they cannot be made (tried again next time). */
    @Synchronized
    fun frames(): ByteArray {
        frames?.let { return it }
        val out = ByteArrayOutputStream()
        try {
            val encoder = FlacEncoder(codec()) { if (!isHeader(it)) out.write(it) }
            try {
                encoder.feed(ByteArray(PCM_BYTES), PCM_BYTES)
                encoder.finish()
            } finally {
                encoder.release()
            }
        } catch (_: Exception) {
            return ByteArray(0)
        }
        return out.toByteArray().also { if (it.isNotEmpty()) frames = it }
    }
}
