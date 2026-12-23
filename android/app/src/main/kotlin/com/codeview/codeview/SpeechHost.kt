package com.codeview.codeview

/** Runs things on the main thread, now or later (a Handler in the app). */
interface MainThread {
    fun post(task: Runnable)

    fun postDelayed(task: Runnable, delayMs: Long)

    fun remove(task: Runnable)
}

/**
 * Keeps the ONE current dictation: only its events reach Dart, and its end
 * never touches the next one (a late event of an old session used to stop
 * the new one's watchdog, and the microphone could stay on for good).
 *
 * Called on the main thread; a session's events arrive from its own threads
 * and are handled on the main thread.
 */
class SpeechHost(
    private val main: MainThread,
    private val send: (method: String, session: Int, value: Any?) -> Unit,
    /** The keyboard may show again. */
    private val restoreKeyboard: () -> Unit,
) {
    companion object {
        /**
         * Failsafe for a STUCK session, not a limit for a dictation: pushed
         * forward by every heartbeat (~1 s) while audio is recorded.
         */
        const val STUCK_MS = 25_000L

        /** From the release to the text, at most. */
        const val FINISH_MS = 60_000L
    }

    private var current: SpeechSession? = null
    private var currentId = 0
    private var released = false
    private var watchdog: Runnable? = null

    /** The last clip, when it did not get through (in memory only). */
    private var unsent: ByteArray? = null

    /**
     * Starts the session made by [create] (it gets the event and heartbeat
     * callbacks); one still running is thrown away first.
     */
    fun start(
        id: Int,
        create: (emit: (String, Any?) -> Unit, onHeartbeat: () -> Unit) -> SpeechSession,
    ) {
        current?.cancel()
        unsent = null
        lateinit var session: SpeechSession
        session = create(
            { method, value -> main.post { onEvent(session, id, method, value) } },
            { main.post { if (current === session && !released) arm(STUCK_MS) } },
        )
        current = session
        currentId = id
        released = false
        arm(STUCK_MS)
        session.start()
    }

    /**
     * Sends the last clip that did not get through once more, in the session
     * made by [create]; false when there is none (any more).
     */
    fun retry(
        id: Int,
        create: (clip: ByteArray, emit: (String, Any?) -> Unit) -> SpeechSession,
    ): Boolean {
        val clip = unsent ?: return false
        start(id) { emit, _ -> create(clip, emit) }
        stop(id)
        return true
    }

    /** The button was released: the text follows as an event. */
    fun stop(id: Int?) {
        val session = matching(id) ?: return
        released = true
        arm(FINISH_MS)
        session.stop()
    }

    /** Throws the current dictation away; no event follows. */
    fun cancel(id: Int?) {
        val session = matching(id) ?: return
        forget()
        session.cancel()
        restoreKeyboard()
    }

    /** The app's page is going away: nobody is left to hear about it. */
    fun dispose() {
        unsent = null
        val session = current ?: return
        forget()
        session.cancel()
    }

    private fun matching(id: Int?) = current?.takeIf { id == null || id == currentId }

    private fun onEvent(session: SpeechSession, id: Int, method: String, value: Any?) {
        if (current !== session) return
        if (method == "onResult" || method == "onError") {
            forget()
            // After a result the keyboard stays away until Dart has
            // inserted the text and says so.
            if (method == "onError") {
                unsent = session.unsent
                restoreKeyboard()
            }
        }
        send(method, id, value)
    }

    private fun forget() {
        current = null
        watchdog?.let(main::remove)
        watchdog = null
    }

    private fun arm(delayMs: Long) {
        watchdog?.let(main::remove)
        val session = current ?: return
        val task = Runnable { if (current === session) session.fail("timeout") }
        watchdog = task
        main.postDelayed(task, delayMs)
    }
}
