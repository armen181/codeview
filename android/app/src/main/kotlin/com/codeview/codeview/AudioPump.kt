package com.codeview.codeview

import java.io.IOException

/**
 * Moves audio from the microphone ([read]) into the [encoder] until the
 * recording should end, and ends the stream.
 *
 * A microphone or encoder that breaks in the middle (another app takes the
 * microphone, a headset goes) ends the recording like a release: what was
 * said so far is worth sending. Only without any audio it is an error.
 */
class AudioPump(
    private val encoder: FlacEncoder,
    private val control: RecorderControl,
    private val aborted: () -> Boolean,
    /** Turns the microphone off, before the last frames are encoded. */
    private val micOff: () -> Unit,
    /** Fills the buffer; the number of bytes, or an error below 0. */
    private val read: (ByteArray) -> Int,
) {
    companion object {
        const val CHUNK_BYTES = GoogleSpeechApi.SAMPLE_RATE / 5 // 0.1 s: a release is noticed quickly
        const val MAX_EMPTY_READS = 20
        const val EMPTY_READ_PAUSE_MS = 10L
    }

    private var hasAudio = false

    fun record() {
        orWhatWasSaid { pump() }
        micOff()
        if (aborted()) return
        // The service finishes the last word only when silence follows it;
        // same encoder, so it stays one stream.
        orWhatWasSaid {
            encoder.feed(ByteArray(FlacSilence.PCM_BYTES), FlacSilence.PCM_BYTES)
            encoder.finish()
        }
    }

    private inline fun orWhatWasSaid(step: () -> Unit) {
        try {
            step()
        } catch (e: Exception) {
            if (!hasAudio) throw e
        }
    }

    private fun pump() {
        val pcm = ByteArray(CHUNK_BYTES)
        var emptyReads = 0
        while (control.wantsMore()) {
            val size = read(pcm)
            if (aborted()) return
            if (size < 0) throw IOException("microphone read failed ($size)")
            if (size == 0) {
                if (++emptyReads > MAX_EMPTY_READS) throw IOException("no audio arrives")
                Thread.sleep(EMPTY_READ_PAUSE_MS)
                continue
            }
            emptyReads = 0
            encoder.feed(pcm, size)
            hasAudio = true
            control.onAudio(pcm, size)
        }
    }
}
