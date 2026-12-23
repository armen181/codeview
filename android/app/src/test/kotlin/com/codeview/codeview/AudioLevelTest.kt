package com.codeview.codeview

import kotlin.math.PI
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioLevelTest {
    private fun tone(peak: Int): ByteArray {
        val pcm = ByteArray(3200)
        for (i in 0 until 1600) {
            val sample = (peak * sin(2 * PI * i / 40)).toInt()
            pcm[2 * i] = sample.toByte()
            pcm[2 * i + 1] = (sample shr 8).toByte()
        }
        return pcm
    }

    @Test
    fun `silence is 0, a loud voice 1, speech in between`() {
        assertEquals(0.0, audioLevel(ByteArray(3200), 3200), 0.0)
        assertEquals(0.0, audioLevel(tone(20), 3200), 0.0)
        assertEquals(1.0, audioLevel(tone(32000), 3200), 0.0)
        val quiet = audioLevel(tone(600), 3200)
        val normal = audioLevel(tone(4000), 3200)
        assertTrue("$quiet < $normal", quiet in 0.1..0.5 && normal in 0.5..0.95)
    }

    @Test
    fun `only the recorded part counts`() {
        val pcm = tone(32000).copyOf(6400)
        assertEquals(1.0, audioLevel(pcm, 3200), 0.0)
        assertEquals(0.0, audioLevel(pcm, 0), 0.0)
    }
}
