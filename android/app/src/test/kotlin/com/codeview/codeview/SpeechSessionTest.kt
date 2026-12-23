package com.codeview.codeview

import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit.SECONDS
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Records "audio" (100 ms chunks on a fake clock) until told to end. */
class FakeRecorder(
    private val clock: AtomicLong,
    private val clip: ByteArray = ByteArray(5000),
) : SpeechRecorder {
    val started = CountDownLatch(1)
    val finished = CountDownLatch(1)
    @Volatile var aborted = false
    @Volatile var failure: Exception? = null
    @Volatile var recordedMs = 0

    /** The clock moves only while this is true. */
    @Volatile var running = true

    override fun record(control: RecorderControl): ByteArray {
        try {
            control.onStarted()
            started.countDown()
            while (control.wantsMore() && !aborted) {
                failure?.let { throw it }
                Thread.sleep(1)
                if (!running) continue
                clock.addAndGet(100)
                recordedMs += 100
                control.onAudio(ByteArray(3200), 3200)
            }
            return clip
        } finally {
            finished.countDown()
        }
    }

    override fun snapshot() = clip

    override fun abort() {
        aborted = true
    }
}

class FakeApi(private vararg val answers: () -> String?) : SpeechApi {
    val calls = LinkedBlockingQueue<Int>()
    @Volatile var aborted = false
    private var next = 0

    override fun recognize(flac: ByteArray): String? {
        val answer = answers[minOf(next++, answers.size - 1)]
        calls += flac.size
        return answer()
    }

    override fun abort() {
        aborted = true
    }
}

class SpeechSessionTest {
    private val clock = AtomicLong()
    private val events = LinkedBlockingQueue<Pair<String, Any?>>()
    private val recorder = FakeRecorder(clock)

    private fun session(
        api: SpeechApi,
        preview: Boolean = false,
        previewApi: SpeechApi = api,
        recorder: SpeechRecorder = this.recorder,
        onHeartbeat: () -> Unit = {},
        onLevel: (Double) -> Unit = {},
        pause: (Long) -> Unit = { Thread.sleep(1) },
    ) = SpeechSession(
        recorder = recorder,
        api = api,
        preview = preview,
        emit = { method, value -> events += method to value },
        onHeartbeat = onHeartbeat,
        onLevel = onLevel,
        previewApi = previewApi,
        now = clock::get,
        pause = pause,
    )

    private fun nextEvent() = events.poll(5, SECONDS)

    private fun noMoreEvents() = assertNull(events.poll(100, java.util.concurrent.TimeUnit.MILLISECONDS))

    private fun hold(session: SpeechSession) {
        session.start()
        assertEquals("onListening" to null, nextEvent())
    }

    @Test
    fun `press, release, text`() {
        val session = session(FakeApi({ "hello" }))
        hold(session)
        session.stop()
        assertEquals("onResult" to "hello", nextEvent())
        noMoreEvents()
    }

    @Test
    fun `a quarter of a second is recorded after the release`() {
        val session = session(FakeApi({ "hello" }))
        hold(session)
        recorder.running = false
        Thread.sleep(20)
        val before = recorder.recordedMs
        session.stop()
        recorder.running = true
        nextEvent()
        assertEquals(300, recorder.recordedMs - before) // 250 ms in 100 ms chunks
    }

    @Test
    fun `the level is told while the button is held, not after`() {
        val levels = LinkedBlockingQueue<Double>()
        val session = session(FakeApi({ "hello" }), onLevel = { levels += it })
        hold(session)
        assertEquals(0.0, levels.poll(5, SECONDS)!!, 0.0)
        recorder.running = false
        Thread.sleep(20)
        session.stop()
        levels.clear()
        recorder.running = true
        assertEquals("onResult" to "hello", nextEvent())
        assertTrue(levels.isEmpty())
    }

    @Test
    fun `cancel sends nothing, turns the microphone off and stays quiet`() {
        val api = FakeApi({ "hello" })
        val session = session(api)
        hold(session)
        session.cancel()
        assertTrue(recorder.finished.await(5, SECONDS))
        assertTrue(recorder.aborted)
        noMoreEvents()
        assertTrue(api.calls.isEmpty())
    }

    @Test
    fun `a cancel while the text is awaited keeps it quiet`() {
        val gate = CountDownLatch(1)
        val api = FakeApi({ gate.await(5, SECONDS); "late" })
        val session = session(api)
        hold(session)
        session.stop()
        api.calls.poll(5, SECONDS)
        session.cancel()
        gate.countDown()
        noMoreEvents()
    }

    @Test
    fun `exactly one final event, also when it took too long`() {
        val gate = CountDownLatch(1)
        val api = FakeApi({ gate.await(5, SECONDS); "late" })
        val session = session(api)
        hold(session)
        session.stop()
        api.calls.poll(5, SECONDS)
        session.fail("timeout")
        gate.countDown()
        assertEquals("onError" to "timeout", nextEvent())
        noMoreEvents()
        assertTrue(api.aborted)
    }

    @Test
    fun `a short gap in the network does not cost the dictation`() {
        val gap = { throw IOException("no route") }
        val api = FakeApi(gap, gap, gap, gap, { "at last" })
        val waits = LinkedBlockingQueue<Long>()
        val session = session(api, pause = { waits += it })
        hold(session)
        session.stop()
        assertEquals("onResult" to "at last", nextEvent())
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L), waits.toList())
        assertNull(session.unsent)
    }

    @Test
    fun `cancelled between two tries, it is not sent again`() {
        val api = FakeApi({ throw IOException("no route") })
        lateinit var session: SpeechSession
        session = session(api, pause = { session.cancel() })
        hold(session)
        session.stop()
        noMoreEvents()
        assertEquals(1, api.calls.size)
    }

    @Test
    fun `a longer one is a network error and the clip is kept, a refusal is not repeated`() {
        val down = FakeApi({ throw IOException("reset") })
        val session = session(down).also { hold(it); it.stop() }
        assertEquals("onError" to "network", nextEvent())
        assertEquals(5, down.calls.size)
        assertEquals(5000, session.unsent?.size)

        // Sent once more, without a microphone.
        val again = session(FakeApi({ "here" }), recorder = SavedClip(session.unsent!!))
        again.start()
        assertEquals("onResult" to "here", nextEvent())

        val refused = FakeApi({ throw SpeechHttpException(403) })
        session(refused, recorder = FakeRecorder(clock)).let { hold(it); it.stop() }
        assertEquals("onError" to "network", nextEvent())
        assertEquals(1, refused.calls.size)
    }

    @Test
    fun `nothing understood and an empty clip are no-match`() {
        val session = session(FakeApi({ null })).also { hold(it); it.stop() }
        assertEquals("onError" to "no-match", nextEvent())
        assertNull("nothing to send again", session.unsent)

        val api = FakeApi({ "x" })
        session(api, recorder = FakeRecorder(clock, ByteArray(0))).let { hold(it); it.stop() }
        assertEquals("onError" to "no-match", nextEvent())
        assertTrue(api.calls.isEmpty())
    }

    @Test
    fun `a broken microphone is an error at once`() {
        val api = FakeApi({ "x" })
        val session = session(api)
        hold(session)
        recorder.failure = IOException("dead")
        assertEquals("onError" to "audio", nextEvent())
        session.stop()
        noMoreEvents()
        assertTrue(api.calls.isEmpty())
    }

    @Test
    fun `without the preview nothing is sent while the button is held`() {
        val beats = LinkedBlockingQueue<Long>()
        val api = FakeApi({ "x" })
        val session = session(api, onHeartbeat = { beats += clock.get() })
        hold(session)
        val first = beats.poll(5, SECONDS)!!
        val second = beats.poll(5, SECONDS)!!
        assertEquals(1000, second - first)
        assertTrue(api.calls.isEmpty())
        session.stop()
        nextEvent()
    }

    @Test
    fun `one preview at a time, dropped at the release`() {
        val gate = CountDownLatch(1)
        val previews = FakeApi({ "hel" }, { gate.await(5, SECONDS); "late partial" })
        val session = session(FakeApi({ "hello" }), preview = true, previewApi = previews)
        hold(session)
        assertEquals("onPartial" to "hel", nextEvent())
        previews.calls.poll(5, SECONDS)
        previews.calls.poll(5, SECONDS) // the second one hangs ...
        Thread.sleep(30)
        assertTrue("no third one meanwhile", previews.calls.isEmpty())
        session.stop()
        assertEquals("onResult" to "hello", nextEvent())
        gate.countDown()
        noMoreEvents() // ... and its text comes too late
        assertTrue(previews.aborted)
    }

    @Test
    fun `long clips are previewed less often`() {
        assertEquals(1000, SpeechSession.previewIntervalMs(0))
        assertEquals(1000, SpeechSession.previewIntervalMs(5_000))
        assertEquals(6000, SpeechSession.previewIntervalMs(30_000))
        assertEquals(10_000, SpeechSession.previewIntervalMs(600_000))
    }

    @Test
    fun `sending again helps against a lost connection, not a refusal`() {
        assertTrue(SpeechSession.worthRetry(IOException("reset")))
        assertTrue(SpeechSession.worthRetry(SpeechHttpException(503)))
        assertFalse(SpeechSession.worthRetry(SpeechHttpException(400)))
    }
}
