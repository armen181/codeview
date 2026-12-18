package com.codeview.codeview

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Direct client for Google's free speech-to-text batch endpoint (the same
 * one Chrome's fallback uses — see the stt/ investigation).
 *
 * Device-independent: no dependency on the device's speech-recognition
 * service, so push-to-talk works on ANY Android device with internet.
 * Online only — there is no local model. The full-duplex streaming
 * variant was investigated but requires HTTP/2, which the platform's
 * HttpURLConnection does not negotiate; the batch POST is universal.
 *
 * Flow: 16 kHz mono PCM -> MediaCodec FLAC encoder -> one POST
 * (audio/x-flac) -> newline-delimited JSON -> best transcript.
 */
class GoogleSpeechClient(
    private val emitEvent: (method: String, argument: Any?) -> Unit,
    /**
     * Optional heartbeat: invoked from the probe loop roughly every second
     * while a session is still running (the user still holds the button).
     * The caller (MainActivity) uses it to roll the session-timeout
     * deadline forward, so an ACTIVE dictation is never cut off — only a
     * stuck session (probes stopped) times out.
     */
    private val onHeartbeat: (() -> Unit)? = null,
) {
    companion object {
        private const val TAG = "GoogleSpeech"
        private const val SAMPLE_RATE = 16000
        private const val API_KEY = "AIzaSyBOti4mM-6x9WDnZIjIeyEU21OpBXqWBgw"
        private const val PROBE_INTERVAL_MS = 1000L
        private const val MIN_PROBE_BYTES = 4096 // ~0.4 s of FLAC
        private const val BATCH_URL =
            "http://www.google.com/speech-api/v2/recognize"
    }

    private val running = AtomicBoolean(false)
    private val stopRequested = AtomicBoolean(false)
    private var record: AudioRecord? = null
    private var codec: MediaCodec? = null
    private var recordingThread: Thread? = null
    private var language = "en-US"

    private val batchStream = ByteArrayOutputStream()
    private val finalResultSent = AtomicBoolean(false)
    private val batchStarted = AtomicBoolean(false)
    private var probeSeq = 0
    private var lastShownProbe = 0
    private var probeThread: Thread? = null
    private var silenceTail: ByteArray = ByteArray(0)

    /** True while a session is in flight. */
    val isRunning: Boolean get() = running.get()

    /** Starts recording + encoding; events flow via [emitEvent]. */
    fun start(languages: List<String>) {
        if (!running.compareAndSet(false, true)) return
        stopRequested.set(false)
        language = languages.firstOrNull { it.isNotBlank() } ?: "en-US"
        try {
            val record = createAudioRecord()
            val codec = createFlacEncoder()
            this.record = record
            this.codec = codec
            record.startRecording()
            codec.start()
            emitEvent("onListening", null)
            recordingThread = Thread({ recordLoop(record, codec) }, "stt-record")
            recordingThread!!.start()
            silenceTail = buildSilenceTail()
            startProbes()
        } catch (e: Exception) {
            Log.e(TAG, "start failed", e)
            cleanup()
            emitEvent("onError", "audio")
        }
    }

    /** Stops recording; the batch POST fires when the encoder finishes. */
    fun stop() {
        stopRequested.set(true)
    }

    private fun createAudioRecord(): AudioRecord {
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        return AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            maxOf(minBuf * 2, SAMPLE_RATE / 10),
        )
    }

    private fun createFlacEncoder(): MediaCodec {
        val format = MediaFormat.createAudioFormat("audio/flac", SAMPLE_RATE, 1)
        format.setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
        return MediaCodec.createEncoderByType("audio/flac").apply {
            configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        }
    }

    /** PCM -> FLAC frames, accumulated for the batch POST. */
    private fun recordLoop(record: AudioRecord, codec: MediaCodec) {
        val pcm = ByteArray(SAMPLE_RATE / 2) // 0.5 s
        val info = MediaCodec.BufferInfo()
        try {
            while (!stopRequested.get()) {
                val inIndex = codec.dequeueInputBuffer(10_000)
                if (inIndex < 0) continue
                val buffer = codec.getInputBuffer(inIndex)!!
                // The encoder's input buffer is smaller than our PCM
                // chunk — read at most what fits.
                val read = record.read(pcm, 0, minOf(pcm.size, buffer.remaining()))
                if (read <= 0) {
                    codec.queueInputBuffer(inIndex, 0, 0, 0, 0)
                    continue
                }
                buffer.put(pcm, 0, read)
                codec.queueInputBuffer(inIndex, 0, read, 0, 0)
                drainEncoder(codec, info)
            }
            // Flush the encoder tail so the FLAC stream is complete.
            val inIndex = codec.dequeueInputBuffer(10_000)
            if (inIndex >= 0) {
                codec.queueInputBuffer(
                    inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                )
            }
            drainEncoder(codec, info)
            codec.stop()
        } catch (e: Exception) {
            Log.e(TAG, "record loop failed", e)
            if (!stopRequested.get()) emitEvent("onError", "audio")
        } finally {
            try {
                record.stop()
            } catch (_: Exception) {}
            record.release()
            try {
                codec.release()
            } catch (_: Exception) {}
            this.record = null
            this.codec = null
            postBatch()
        }
    }

    /**
     * Encodes ~0.6 s of silence with a scratch FLAC encoder and returns
     * the frames (without the header). Appending these to a probe/final
     * clip gives Google's decoder the trailing silence it needs to
     * finalize — without it, clips ending mid-utterance return nothing.
     */
    private fun buildSilenceTail(): ByteArray {
        return try {
            val format = MediaFormat.createAudioFormat("audio/flac", SAMPLE_RATE, 1)
            format.setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            val codec = MediaCodec.createEncoderByType("audio/flac")
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val out = ByteArrayOutputStream()
            val info = MediaCodec.BufferInfo()
            val inIndex = codec.dequeueInputBuffer(10_000)
            if (inIndex >= 0) {
                val buf = codec.getInputBuffer(inIndex)!!
                buf.clear()
                val bytes = ByteArray(SAMPLE_RATE * 6 / 10 * 2) // zeros
                buf.put(bytes)
                codec.queueInputBuffer(
                    inIndex, 0, bytes.size, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                )
                var skipFirst = true
                while (true) {
                    val outIndex = codec.dequeueOutputBuffer(info, 10_000)
                    if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) break
                    if (outIndex >= 0) {
                        val ob = codec.getOutputBuffer(outIndex)!!
                        val frame = ByteArray(info.size)
                        ob.get(frame)
                        codec.releaseOutputBuffer(outIndex, false)
                        // The first output is the STREAMINFO header —
                        // the real stream already carries one.
                        if (!skipFirst) out.write(frame)
                        skipFirst = false
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    }
                }
            }
            codec.stop()
            codec.release()
            out.toByteArray()
        } catch (_: Exception) {
            ByteArray(0)
        }
    }

    private fun drainEncoder(codec: MediaCodec, info: MediaCodec.BufferInfo) {
        while (true) {
            val outIndex = codec.dequeueOutputBuffer(info, 10_000)
            if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) return
            if (outIndex >= 0) {
                val out = codec.getOutputBuffer(outIndex)!!
                val frame = ByteArray(info.size)
                out.get(frame)
                codec.releaseOutputBuffer(outIndex, false)
                synchronized(batchStream) { batchStream.write(frame) }
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }
    }

    /**
     * Live preview probes: while the user still holds the button, POST
     * the audio recorded SO FAR every second and surface the recognized
     * text as a partial — the preview window updates during the hold.
     * The release POST remains authoritative for the input.
     */
    private fun startProbes() {
        probeThread = Thread({
            try {
                while (running.get() && !stopRequested.get()) {
                    Thread.sleep(PROBE_INTERVAL_MS)
                    if (!running.get() || stopRequested.get()) break
                    onHeartbeat?.invoke()
                    probe()
                }
            } catch (_: InterruptedException) {
            }
        }, "stt-probe").also { it.start() }
    }

    private fun probe() {
        val seq = ++probeSeq
        val flac = synchronized(batchStream) { batchStream.toByteArray() }
        if (flac.size < MIN_PROBE_BYTES) return
        val payload = flac + silenceTail
        Log.d(TAG, "probe #$seq posted (${payload.size} bytes)")
        Thread({
            try {
                val url = URL(
                    "$BATCH_URL?client=chromium&lang=$language&key=$API_KEY&pFilter=0",
                )
                val conn = url.openConnection() as HttpURLConnection
                conn.connectTimeout = 10_000
                conn.readTimeout = 15_000
                conn.requestMethod = "POST"
                conn.doOutput = true
                conn.setRequestProperty(
                    "Content-Type", "audio/x-flac; rate=$SAMPLE_RATE",
                )
                conn.outputStream.use { it.write(payload) }
                val text = parseBatchResponse(conn.inputStream)
                Log.d(TAG, "probe #$seq -> ${text ?: "(empty)"} " +
                    "(running=${running.get()}, final=${finalResultSent.get()})")
                if (text != null && running.get() && !finalResultSent.get() &&
                    seq > lastShownProbe
                ) {
                    lastShownProbe = seq
                    emitEvent("onPartial", text)
                }
            } catch (_: Exception) {
            }
        }, "stt-probe-post").start()
    }

    /** Universal batch POST: whole FLAC -> Google -> best transcript. */
    private fun postBatch() {
        if (finalResultSent.get() || !batchStarted.compareAndSet(false, true)) {
            return
        }
        val flac = synchronized(batchStream) { batchStream.toByteArray() }
        if (flac.isEmpty()) {
            emitEvent("onError", "no-match")
            finishSession()
            return
        }
        Thread({
            try {
                val url = URL(
                    "$BATCH_URL?client=chromium&lang=$language&key=$API_KEY&pFilter=0",
                )
                val conn = url.openConnection() as HttpURLConnection
                conn.connectTimeout = 15_000
                conn.readTimeout = 30_000
                conn.requestMethod = "POST"
                conn.doOutput = true
                conn.setRequestProperty(
                    "Content-Type", "audio/x-flac; rate=$SAMPLE_RATE",
                )
                conn.outputStream.use { it.write(flac + silenceTail) }
                val text = parseBatchResponse(conn.inputStream)
                if (text != null) {
                    emitResult(text)
                } else {
                    emitEvent("onError", "no-match")
                }
            } catch (e: Exception) {
                Log.w(TAG, "batch failed: ${e.message}")
                emitEvent("onError", "network")
            } finally {
                finishSession()
            }
        }, "stt-batch").start()
    }

    /** Batch endpoint: newline-delimited JSON; best alternative wins. */
    private fun parseBatchResponse(input: InputStream): String? {
        val text = input.readBytes().toString(Charsets.UTF_8)
        var best: String? = null
        var bestConf = -1.0
        for (line in text.lineSequence()) {
            if (line.isBlank()) continue
            try {
                val obj = org.json.JSONObject(line)
                val results = obj.optJSONArray("result") ?: continue
                for (i in 0 until results.length()) {
                    val alts = results.getJSONObject(i).optJSONArray("alternative")
                        ?: continue
                    for (j in 0 until alts.length()) {
                        val alt = alts.getJSONObject(j)
                        val transcript = alt.optString("transcript")
                        if (transcript.isEmpty()) continue
                        val conf = alt.optDouble("confidence", -1.0)
                        if (conf > bestConf) {
                            bestConf = conf
                            best = transcript
                        }
                    }
                }
            } catch (_: Exception) {}
        }
        return best
    }

    private fun emitResult(text: String) {
        if (finalResultSent.compareAndSet(false, true)) {
            emitEvent("onResult", text)
            finishSession()
        }
    }

    /** Cancels a running session without waiting for results. */
    fun cancel() {
        running.set(false)
        stopRequested.set(true)
        recordingThread?.interrupt()
        recordingThread = null
        probeThread?.interrupt()
        probeThread = null
    }

    private fun finishSession() {
        running.set(false)
        stopRequested.set(true)
        recordingThread?.interrupt()
        recordingThread = null
        probeThread?.interrupt()
        probeThread = null
    }

    private fun cleanup() {
        running.set(false)
        stopRequested.set(true)
    }
}
