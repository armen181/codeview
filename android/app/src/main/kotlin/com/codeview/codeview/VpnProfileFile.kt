package com.codeview.codeview

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream

/** Far more than any profile has, certificates included. */
const val MAX_PROFILE_BYTES = 1024 * 1024

/**
 * The text of a picked profile. A file that cannot be one (a video picked by
 * mistake) is given up on instead of being loaded into memory.
 */
fun readProfileText(input: InputStream): String {
    val bytes = ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val read = input.read(buffer)
        if (read < 0) return bytes.toString(Charsets.UTF_8.name())
        bytes.write(buffer, 0, read)
        if (bytes.size() > MAX_PROFILE_BYTES) throw IOException("not a profile: too large")
    }
}
