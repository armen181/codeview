package com.codeview.codeview

import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit.SECONDS
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The HTTP side against a tiny server on this computer. */
class GoogleSpeechApiTest {
    private val server = ServerSocket(0, 5, InetAddress.getLoopbackAddress())
    private val address = "http://127.0.0.1:${server.localPort}/recognize"

    @After
    fun close() = server.close()

    /** Answers one request with [answer] (null: never) and returns its head. */
    private fun serve(answer: String?): () -> String {
        val head = StringBuilder()
        val read = CountDownLatch(1)
        thread(isDaemon = true) {
            val socket = server.accept()
            val input = socket.getInputStream()
            while (!head.endsWith("\r\n\r\n")) head.append(input.read().toChar())
            val length = Regex("(?i)content-length: (\\d+)").find(head)!!.groupValues[1].toInt()
            repeat(length) { input.read() }
            read.countDown()
            if (answer != null) {
                socket.getOutputStream().write(answer.toByteArray())
                socket.close()
            }
        }
        return {
            assertTrue(read.await(5, SECONDS))
            head.toString()
        }
    }

    private fun ok(body: String) =
        "HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body"

    @Test
    fun `what was said leaves the phone encrypted`() =
        assertEquals("https", java.net.URI(GoogleSpeechApi.BATCH_URL).scheme)

    @Test
    fun `posts the clip and reads the answer`() {
        val head = serve(ok("answer"))
        val api = GoogleSpeechApi("hy-AM", address) { "parsed $it" }
        assertEquals("parsed answer", api.recognize(ByteArray(300)))
        assertTrue(head(), head().startsWith("POST /recognize?client=chromium&lang=hy-AM&"))
        assertTrue(head().contains("audio/x-flac; rate=16000"))
    }

    @Test
    fun `an error status is told apart from a lost connection`() {
        serve("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        val refused = assertThrows(SpeechHttpException::class.java) {
            GoogleSpeechApi("en-US", address) { it }.recognize(ByteArray(3))
        }
        assertEquals(403, refused.status)
    }

    @Test(timeout = 5000)
    fun `abort ends a request the server never answers`() {
        val head = serve(null)
        val api = GoogleSpeechApi("en-US", address) { it }
        thread(isDaemon = true) {
            head()
            api.abort()
        }
        assertThrows(IOException::class.java) { api.recognize(ByteArray(3)) }
        // And nothing is sent afterwards.
        assertThrows(IOException::class.java) { api.recognize(ByteArray(3)) }
    }
}
