package com.codeview.codeview

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer

private const val SAMPLE_RATE = GoogleSpeechApi.SAMPLE_RATE

/**
 * The microphone as 16 kHz mono PCM through the device's FLAC encoder.
 * Everything slow (opening the microphone and the encoder) happens on the
 * session's recording thread.
 */
class FlacRecorder : SpeechRecorder {
    private companion object {
        const val CHUNK_BYTES = SAMPLE_RATE / 5 // 0.1 s: a release is noticed quickly
        const val MIC_BUFFER_BYTES = SAMPLE_RATE * 2 // 1 s: nothing is lost while the encoder opens
        const val MAX_EMPTY_READS = 20
        const val EMPTY_READ_PAUSE_MS = 10L
    }

    private val clip = ByteArrayOutputStream()

    @Volatile private var microphone: AudioRecord? = null
    @Volatile private var aborted = false

    override fun snapshot(): ByteArray = synchronized(clip) { clip.toByteArray() }

    override fun abort() {
        aborted = true
        try {
            microphone?.stop() // ends a blocked read
        } catch (_: IllegalStateException) {
            // Already released.
        }
    }

    override fun record(control: RecorderControl): ByteArray {
        val mic = openMicrophone()
        try {
            if (aborted) return ByteArray(0)
            mic.startRecording()
            if (mic.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                throw IOException("microphone in use")
            }
            control.onStarted()
            val encoder = FlacEncoder(MediaFlacCodec()) { synchronized(clip) { clip.write(it) } }
            try {
                readInto(encoder, mic, control)
                close(mic)
                if (aborted) return ByteArray(0)
                // The service finishes the last word only when silence
                // follows it; same encoder, so it stays one stream.
                encoder.feed(ByteArray(FlacSilence.PCM_BYTES), FlacSilence.PCM_BYTES)
                encoder.finish()
            } finally {
                encoder.release()
            }
        } finally {
            close(mic)
        }
        return snapshot()
    }

    private fun readInto(encoder: FlacEncoder, mic: AudioRecord, control: RecorderControl) {
        val pcm = ByteArray(CHUNK_BYTES)
        var emptyReads = 0
        while (control.wantsMore()) {
            val read = mic.read(pcm, 0, pcm.size)
            if (aborted) return
            if (read < 0) throw IOException("microphone read failed ($read)")
            if (read == 0) {
                if (++emptyReads > MAX_EMPTY_READS) throw IOException("no audio arrives")
                Thread.sleep(EMPTY_READ_PAUSE_MS)
                continue
            }
            emptyReads = 0
            encoder.feed(pcm, read)
            control.onAudio(pcm, read)
        }
    }

    private fun openMicrophone(): AudioRecord {
        val minBuffer = AudioRecord.getMinBufferSize(
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        val mic = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
            maxOf(minBuffer * 2, MIC_BUFFER_BYTES),
        )
        if (mic.state != AudioRecord.STATE_INITIALIZED) {
            mic.release()
            throw IOException("microphone not available")
        }
        microphone = mic
        return mic
    }

    /** Microphone off (once). */
    private fun close(mic: AudioRecord) {
        if (microphone == null) return
        microphone = null
        try {
            mic.stop()
        } catch (_: IllegalStateException) {
            // It never started.
        }
        mic.release()
    }
}

/** The device's FLAC encoder (MediaCodec) behind [FlacCodec]. */
class MediaFlacCodec : FlacCodec {
    private val codec = MediaCodec.createEncoderByType("audio/flac")
    private val info = MediaCodec.BufferInfo()
    private var input = -1

    init {
        try {
            val format = MediaFormat.createAudioFormat("audio/flac", SAMPLE_RATE, 1)
            format.setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
        } catch (e: Exception) {
            codec.release()
            throw e
        }
    }

    override fun nextInput(waitMs: Long): ByteBuffer? {
        input = codec.dequeueInputBuffer(waitMs * 1000)
        return if (input < 0) null else codec.getInputBuffer(input)!!.apply { clear() }
    }

    override fun queueInput(length: Int, positionUs: Long, end: Boolean) {
        val flags = if (end) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
        codec.queueInputBuffer(input, 0, length, positionUs, flags)
    }

    override fun nextOutput(waitMs: Long): FlacOutput? {
        while (true) {
            val index = codec.dequeueOutputBuffer(info, waitMs * 1000)
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER) return null
            if (index < 0) continue // the format or the buffers changed: nothing to read
            val bytes = ByteArray(info.size)
            codec.getOutputBuffer(index)!!.get(bytes)
            codec.releaseOutputBuffer(index, false)
            return FlacOutput(bytes, info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0)
        }
    }

    override fun release() {
        try {
            codec.stop()
        } catch (_: IllegalStateException) {
            // It failed before: release is all that is left.
        }
        codec.release()
    }
}
