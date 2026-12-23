package com.codeview.codeview

import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean

/** What a recorder asks and tells while it records (see [SpeechRecorder]). */
interface RecorderControl {
    /** False once the recording should end (released, or cancelled). */
    fun wantsMore(): Boolean

    /** The microphone is on. */
    fun onStarted()

    /** [size] bytes of [pcm] (16 kHz, 16 bit, mono) were recorded. */
    fun onAudio(pcm: ByteArray, size: Int)
}

/** Turns the microphone into one FLAC clip. */
interface SpeechRecorder {
    /**
     * Records until [RecorderControl.wantsMore] says no and returns the
     * finished clip. Blocks; the microphone is released when it returns or
     * throws.
     */
    fun record(control: RecorderControl): ByteArray

    /** The clip so far, for a live preview. */
    fun snapshot(): ByteArray

    /** Turns the microphone off now; [record] returns soon after. */
    fun abort()
}

/** Sends a clip to the speech service. */
interface SpeechApi {
    /** The recognized text, or null when nothing was understood. */
    @Throws(IOException::class)
    fun recognize(flac: ByteArray): String?

    /** Drops the connection: a running [recognize] fails right away. */
    fun abort()
}

/** A clip recorded before, to be sent once more. */
class SavedClip(private val clip: ByteArray) : SpeechRecorder {
    override fun record(control: RecorderControl) = clip

    override fun snapshot() = clip

    override fun abort() = Unit
}

/** The speech service answered with an error status. */
class SpeechHttpException(val status: Int) : IOException("HTTP $status")

/**
 * One dictation, from the press to its one final event.
 *
 * Emits `onListening`, `onPartial` (only with [preview]) and then EXACTLY
 * ONE of `onResult` / `onError` — or nothing at all after [cancel], which
 * also keeps the clip from being sent. No Android classes in here, so the
 * rules are covered by plain JVM tests (SpeechSessionTest).
 */
class SpeechSession(
    private val recorder: SpeechRecorder,
    private val api: SpeechApi,
    /** Live preview: the clip so far is recognized now and then. */
    private val preview: Boolean,
    private val emit: (method: String, argument: Any?) -> Unit,
    /** About once a second while audio arrives. */
    private val onHeartbeat: () -> Unit = {},
    /** How loud each piece of audio is (see [audioLevel]), until the release. */
    private val onLevel: (Double) -> Unit = {},
    /** The preview's own connection; dropped when the button is released. */
    private val previewApi: SpeechApi = api,
    /** Silence appended to a preview clip, so its last word is finished. */
    private val previewTail: () -> ByteArray = { ByteArray(0) },
    private val now: () -> Long = { System.nanoTime() / 1_000_000 },
    private val pause: (Long) -> Unit = { Thread.sleep(it) },
) {
    companion object {
        const val BYTES_PER_MS = 32 // 16 kHz, 16 bit, mono

        /** Recorded after the release: the last word often ends later. */
        const val RELEASE_TAIL_MS = 250L
        const val HEARTBEAT_MS = 1000L
        const val MIN_PREVIEW_BYTES = 4096 // ~0.4 s of FLAC

        /**
         * The waits before a clip that did not get through is sent again: the
         * phone has often no network for a few seconds (another cell, Wi-Fi
         * to mobile data), and the clip is all there is of a dictation.
         */
        val RETRY_WAITS_MS = longArrayOf(1000, 2000, 4000, 8000)

        /**
         * The wait before the next preview of a clip this long: every preview
         * sends the whole clip again, so a long one is previewed less often.
         */
        fun previewIntervalMs(recordedMs: Long): Long = (recordedMs / 5).coerceIn(1000L, 10_000L)

        /** Whether sending again can help: not when the service said no. */
        fun worthRetry(error: Exception): Boolean =
            error !is SpeechHttpException || error.status >= 500
    }

    /** The final event is out, or the session was cancelled. */
    private val ended = AtomicBoolean(false)

    /** The finished clip while the service has not answered it. */
    @Volatile var unsent: ByteArray? = null
        private set

    @Volatile private var releasedAt: Long? = null
    @Volatile private var recordedMs = 0L
    @Volatile private var previewThread: Thread? = null

    private val control = object : RecorderControl {
        private var lastBeat = 0L

        override fun wantsMore(): Boolean {
            if (ended.get()) return false
            val released = releasedAt ?: return true
            return now() - released < RELEASE_TAIL_MS
        }

        override fun onStarted() {
            if (ended.get()) return
            lastBeat = now()
            emit("onListening", null)
        }

        override fun onAudio(pcm: ByteArray, size: Int) {
            recordedMs += size / BYTES_PER_MS
            if (releasedAt == null && !ended.get()) onLevel(audioLevel(pcm, size))
            val time = now()
            if (time - lastBeat < HEARTBEAT_MS) return
            lastBeat = time
            if (releasedAt == null && !ended.get()) onHeartbeat()
        }
    }

    /** Starts recording on a thread of its own; returns at once. */
    fun start() {
        Thread({ run() }, "stt-record").start()
        if (preview) {
            previewThread = Thread({ previewLoop() }, "stt-preview").also { it.start() }
        }
    }

    /** The button was released: finish the clip and send it. */
    fun stop() {
        if (releasedAt == null) releasedAt = now()
        endPreview()
    }

    /** Throws the dictation away: microphone off, nothing sent, no event. */
    fun cancel() {
        ended.set(true)
        shutDown()
    }

    /** Ends the session from outside (it took too long). */
    fun fail(code: String) {
        finish("onError", code)
        shutDown()
    }

    private fun shutDown() {
        endPreview()
        recorder.abort()
        // Closing a connection counts as network use: not on the UI thread.
        Thread({ api.abort() }, "stt-abort").start()
    }

    private fun endPreview() {
        val thread = previewThread ?: return
        previewThread = null
        thread.interrupt()
        if (previewApi !== api) Thread({ previewApi.abort() }, "stt-preview-abort").start()
    }

    /** The one final event; later ones are dropped. */
    private fun finish(method: String, argument: Any?) {
        if (ended.compareAndSet(false, true)) emit(method, argument)
    }

    private fun run() {
        val clip = try {
            recorder.record(control)
        } catch (_: Exception) {
            finish("onError", "audio")
            return
        } finally {
            endPreview()
        }
        if (clip.isEmpty()) {
            finish("onError", "no-match")
            return
        }
        send(clip)
    }

    private fun send(clip: ByteArray) {
        unsent = clip
        for (wait in longArrayOf(0) + RETRY_WAITS_MS) {
            if (wait > 0) pause(wait)
            if (ended.get()) return
            try {
                val text = api.recognize(clip)
                unsent = null
                if (text == null) finish("onError", "no-match") else finish("onResult", text)
                return
            } catch (e: Exception) {
                if (!worthRetry(e)) break
            }
        }
        finish("onError", "network")
    }

    /** One preview at a time, further apart the longer the clip is. */
    private fun previewLoop() {
        try {
            while (true) {
                pause(previewIntervalMs(recordedMs))
                if (!holding()) return
                val clip = recorder.snapshot()
                if (clip.size < MIN_PREVIEW_BYTES) continue
                val text = try {
                    previewApi.recognize(clip + previewTail())
                } catch (e: InterruptedException) {
                    throw e
                } catch (_: Exception) {
                    null // the next one may get through
                }
                if (text != null && holding()) emit("onPartial", text)
            }
        } catch (_: InterruptedException) {
            // Released.
        }
    }

    private fun holding() = releasedAt == null && !ended.get()
}
