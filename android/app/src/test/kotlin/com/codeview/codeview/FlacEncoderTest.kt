package com.codeview.codeview

import java.io.IOException
import java.nio.ByteBuffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Encodes" by handing the PCM back; its input buffers are [room] bytes. */
private class FakeCodec(private val room: Int, private val header: String? = null) : FlacCodec {
    private val outputs = ArrayDeque<FlacOutput>()
    private var input: ByteBuffer? = null
    var stuck = false
    var neverEnds = false
    var released = 0
    var pieces = 0

    init {
        header?.let { outputs += FlacOutput(it.toByteArray(), false) }
    }

    override fun nextInput(waitMs: Long): ByteBuffer? {
        if (stuck) return null
        return ByteBuffer.allocate(room).also { input = it }
    }

    override fun queueInput(length: Int, positionUs: Long, end: Boolean) {
        val buffer = input!!
        assertEquals("what was announced is what was filled", length, buffer.position())
        if (length > 0) pieces++
        if (length > 0) outputs += FlacOutput(buffer.array().copyOf(length), false)
        if (end && !neverEnds) outputs += FlacOutput(ByteArray(0), true)
    }

    override fun nextOutput(waitMs: Long) = outputs.removeFirstOrNull()

    override fun release() {
        released++
    }
}

class FlacEncoderTest {
    private var time = 0L

    /** Every look at the clock takes a little while. */
    private val clock = { time += 5; time }

    @Test
    fun `audio larger than the codec's buffer goes in in pieces, all of it`() {
        val codec = FakeCodec(room = 4096)
        val out = mutableListOf<Byte>()
        val encoder = FlacEncoder(codec, clock) { out += it.toList() }
        val pcm = ByteArray(19_200) { (it % 127).toByte() }
        encoder.feed(pcm, pcm.size)
        encoder.finish()
        assertArrayEquals(pcm, out.toByteArray())
        assertEquals(5, codec.pieces)
    }

    @Test
    fun `a codec that takes nothing ends with an error, not a hang`() {
        val codec = FakeCodec(room = 4096).apply { stuck = true }
        val encoder = FlacEncoder(codec, clock) {}
        assertThrows(IOException::class.java) { encoder.feed(ByteArray(10), 10) }
    }

    @Test
    fun `the end is awaited half a second at most`() {
        val codec = FakeCodec(room = 4096).apply { neverEnds = true }
        FlacEncoder(codec, clock) {}.finish()
        assertTrue("waited $time ms", time in 500..700)
    }

    @Test
    fun `silence is encoded once, without the stream header`() {
        val made = mutableListOf<FakeCodec>()
        val silence = FlacSilence {
            FakeCodec(room = 4096, header = "fLaC header").also { made += it }
        }
        assertEquals(FlacSilence.PCM_BYTES, silence.frames().size)
        silence.frames()
        assertEquals(1, made.size)
        assertEquals(1, made.single().released)
    }

    @Test
    fun `silence that could not be made is tried again and leaks no codec`() {
        val made = mutableListOf<FakeCodec>()
        val silence = FlacSilence {
            if (made.isEmpty()) {
                // No room at all: feeding it fails.
                object : FlacCodec by FakeCodec(1).also({ made += it }) {
                    override fun queueInput(length: Int, positionUs: Long, end: Boolean) =
                        throw IllegalStateException("broken")
                }
            } else {
                FakeCodec(room = 4096).also { made += it }
            }
        }
        assertEquals(0, silence.frames().size)
        assertEquals(1, made.first().released)
        assertEquals(FlacSilence.PCM_BYTES, silence.frames().size)
    }
}
