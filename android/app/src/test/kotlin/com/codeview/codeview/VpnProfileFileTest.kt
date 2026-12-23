package com.codeview.codeview

import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class VpnProfileFileTest {
    @Test
    fun `a profile is read whole`() {
        val text = "client\nremote vpn.example.test 1194\n# é\n"
        assertEquals(text, readProfileText(ByteArrayInputStream(text.toByteArray())))
    }

    @Test
    fun `a video picked by mistake is not loaded into memory`() {
        var served = 0L
        val endless = object : InputStream() {
            override fun read(): Int = 0

            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                served += length
                return length
            }
        }
        assertThrows(IOException::class.java) { readProfileText(endless) }
        assert(served < 4L * MAX_PROFILE_BYTES) { "read $served bytes" }
    }
}
