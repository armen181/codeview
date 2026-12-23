package com.codeview.codeview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SpeechResponseTest {
    private fun heard(text: String, confidence: Double? = null) =
        SpeechAlternative(text, confidence)

    @Test
    fun `a text without a confidence value is kept`() {
        assertEquals("fix the bug", joinTranscripts(listOf(listOf(heard("fix the bug")))))
    }

    @Test
    fun `all results are joined in order`() {
        assertEquals(
            "fix the bug and run the tests",
            joinTranscripts(
                listOf(
                    listOf(heard("fix the bug", 0.61)),
                    listOf(heard(" and run the tests", 0.97)),
                ),
            ),
        )
    }

    @Test
    fun `of each result the surest alternative counts`() {
        assertEquals(
            "hello world",
            joinTranscripts(
                listOf(listOf(heard("hello word", 0.4), heard("hello world", 0.9), heard("yellow"))),
            ),
        )
    }

    @Test
    fun `without confidence values the first alternative counts`() {
        assertEquals(
            "first",
            joinTranscripts(listOf(listOf(heard(""), heard("first"), heard("second")))),
        )
    }

    @Test
    fun `nothing understood is null`() {
        assertNull(joinTranscripts(emptyList()))
        assertNull(joinTranscripts(listOf(emptyList(), listOf(heard(" ")))))
    }
}
