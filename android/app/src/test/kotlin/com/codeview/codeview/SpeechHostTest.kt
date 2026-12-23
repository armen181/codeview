package com.codeview.codeview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The main thread as a list: the test runs what is due. */
private class FakeMain : MainThread {
    private val tasks = mutableListOf<Pair<Long, Runnable>>()
    var time = 0L

    override fun post(task: Runnable) = postDelayed(task, 0)

    override fun postDelayed(task: Runnable, delayMs: Long) {
        tasks += (time + delayMs) to task
    }

    override fun remove(task: Runnable) {
        tasks.removeAll { it.second === task }
    }

    fun advance(ms: Long) {
        val end = time + ms
        while (true) {
            val due = tasks.filter { it.first <= end }.minByOrNull { it.first } ?: break
            tasks.remove(due)
            time = maxOf(time, due.first)
            due.second.run()
        }
        time = end
    }

    val pending get() = tasks.size
}

/** Does nothing by itself; counts how it was ended. */
private class IdleRecorder : SpeechRecorder {
    @Volatile var aborts = 0

    override fun record(control: RecorderControl): ByteArray {
        while (control.wantsMore()) Thread.sleep(1)
        return ByteArray(0)
    }

    override fun snapshot() = ByteArray(0)

    override fun abort() {
        aborts++
    }
}

class SpeechHostTest {
    private val main = FakeMain()
    private val sent = mutableListOf<String>()
    private var keyboard = 0
    private val host = SpeechHost(
        main = main,
        send = { method, session, value -> sent += "$method#$session($value)" },
        restoreKeyboard = { keyboard++ },
    )

    private inner class Started(id: Int) {
        lateinit var emit: (String, Any?) -> Unit
        lateinit var beat: () -> Unit
        val recorder = IdleRecorder()

        init {
            host.start(id) { emit, onHeartbeat ->
                this.emit = emit
                beat = onHeartbeat
                // Its own events go nowhere: the test speaks for it, except
                // for a timeout, which the host asks for.
                SpeechSession(
                    recorder = recorder,
                    api = FakeApi({ null }),
                    preview = false,
                    emit = { method, value -> if (value == "timeout") emit(method, value) },
                )
            }
        }
    }

    @Test
    fun `events carry the id of their session`() {
        val one = Started(1)
        one.emit("onListening", null)
        one.emit("onResult", "hello")
        main.advance(0)
        assertEquals(listOf("onListening#1(null)", "onResult#1(hello)"), sent)
        assertEquals("the watchdog is gone", 0, main.pending)
        assertEquals("the keyboard waits for Dart's done", 0, keyboard)
    }

    @Test
    fun `a late event of an old session does not end the new one`() {
        val old = Started(1)
        host.cancel(1)
        val new = Started(2)
        old.emit("onError", "no-match")
        old.beat()
        main.advance(0)
        assertTrue(sent.isEmpty())

        // The new one still has its watchdog: a stuck microphone goes off.
        main.advance(SpeechHost.STUCK_MS)
        assertEquals(listOf("onError#2(timeout)"), sent)
        assertEquals(1, new.recorder.aborts)
    }

    @Test
    fun `a new start throws away one still running`() {
        val old = Started(1)
        Started(2)
        assertEquals(1, old.recorder.aborts)
        host.cancel(null)
    }

    @Test
    fun `cancel frees the keyboard and says nothing, for its own session only`() {
        val one = Started(1)
        host.cancel(7)
        assertEquals(0, one.recorder.aborts)
        host.cancel(1)
        assertEquals(1, one.recorder.aborts)
        assertEquals(1, keyboard)
        main.advance(SpeechHost.FINISH_MS)
        assertTrue(sent.isEmpty())
    }

    @Test
    fun `heartbeats keep a long dictation going`() {
        val one = Started(1)
        repeat(100) {
            main.advance(1000)
            one.beat()
        }
        main.advance(0)
        assertTrue(sent.isEmpty())
        host.cancel(1)
    }

    @Test
    fun `after the release there is one minute for the text`() {
        val one = Started(1)
        one.beat() // on its way while the button is released
        host.stop(1)
        main.advance(SpeechHost.FINISH_MS - 1)
        assertTrue(sent.isEmpty())
        main.advance(1)
        assertEquals(listOf("onError#1(timeout)"), sent)
        assertEquals(1, keyboard)
    }

    @Test
    fun `dispose ends the dictation without an event`() {
        val one = Started(1)
        host.dispose()
        one.emit("onResult", "late")
        main.advance(SpeechHost.FINISH_MS)
        assertEquals(1, one.recorder.aborts)
        assertTrue(sent.isEmpty())
    }

    /** A session whose clip did not get through. */
    private fun lost(id: Int, clip: ByteArray): (String, Any?) -> Unit {
        lateinit var tell: (String, Any?) -> Unit
        val done = java.util.concurrent.CountDownLatch(1)
        host.start(id) { emit, _ ->
            tell = emit
            SpeechSession(
                recorder = SavedClip(clip),
                api = FakeApi({ throw SpeechHttpException(403) }),
                preview = false,
                emit = { method, _ -> if (method == "onError") done.countDown() },
            )
        }
        host.stop(id)
        assertTrue(done.await(5, java.util.concurrent.TimeUnit.SECONDS))
        return tell
    }

    private fun retry(id: Int): ByteArray? {
        var clip: ByteArray? = null
        val started = host.retry(id) { kept, _ ->
            clip = kept
            SpeechSession(IdleRecorder(), FakeApi({ null }), preview = false, emit = { _, _ -> })
        }
        assertEquals(clip != null, started)
        return clip
    }

    @Test
    fun `what did not get through can be sent again, until it does`() {
        assertEquals(null, retry(1))
        lost(2, byteArrayOf(1, 2, 3))("onError", "network")
        main.advance(0)
        assertEquals(listOf<Byte>(1, 2, 3), retry(3)?.toList())
        // Under way: it is not kept a second time.
        assertEquals(null, retry(4))
    }

    @Test
    fun `it gets as long as after a release`() {
        lost(1, byteArrayOf(1))("onError", "network")
        main.advance(0)
        host.retry(2) { clip, emit ->
            SpeechSession(
                recorder = SavedClip(clip),
                api = FakeApi({ Thread.sleep(200); null }),
                preview = false,
                emit = { method, value -> if (value == "timeout") emit(method, value) },
            )
        }
        sent.clear()
        main.advance(SpeechHost.FINISH_MS - 1)
        assertEquals(emptyList<String>(), sent)
        main.advance(2)
        assertEquals(listOf("onError#2(timeout)"), sent)
    }

    @Test
    fun `a new dictation, a cancel or the end of the page drops it`() {
        lost(1, byteArrayOf(1))("onError", "network")
        main.advance(0)
        Started(2)
        host.cancel(2)
        assertEquals(null, retry(3))

        lost(4, byteArrayOf(1))
        host.cancel(4)
        assertEquals(null, retry(5))

        lost(6, byteArrayOf(1))("onError", "network")
        main.advance(0)
        host.dispose()
        assertEquals(null, retry(7))
    }
}
