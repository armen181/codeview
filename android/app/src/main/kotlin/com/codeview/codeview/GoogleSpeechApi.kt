package com.codeview.codeview

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Google's free speech-to-text batch endpoint (the one Chrome's fallback
 * uses): one POST with the whole FLAC clip, newline-delimited JSON back.
 *
 * Device-independent: no dependency on the device's speech-recognition
 * service, so push-to-talk works on ANY Android device with internet.
 * Online only — there is no local model. The full-duplex streaming variant
 * needs HTTP/2, which the platform's HttpURLConnection does not negotiate.
 *
 * One instance per use: after [abort] it stays closed.
 */
class GoogleSpeechApi(
    private val language: String,
    private val address: String = BATCH_URL,
    private val parse: (String) -> String? = ::parseSpeechResponse,
) : SpeechApi {
    companion object {
        private const val API_KEY = "AIzaSyBOti4mM-6x9WDnZIjIeyEU21OpBXqWBgw"
        private const val BATCH_URL = "http://www.google.com/speech-api/v2/recognize"
        const val SAMPLE_RATE = 16000
    }

    @Volatile private var connection: HttpURLConnection? = null
    @Volatile private var aborted = false

    override fun recognize(flac: ByteArray): String? {
        val lang = URLEncoder.encode(language, "UTF-8")
        val conn = URL("$address?client=chromium&lang=$lang&key=$API_KEY&pFilter=0")
            .openConnection() as HttpURLConnection
        connection = conn
        try {
            if (aborted) throw IOException("aborted")
            conn.connectTimeout = 15_000
            conn.readTimeout = 30_000
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "audio/x-flac; rate=$SAMPLE_RATE")
            conn.outputStream.use { it.write(flac) }
            val status = conn.responseCode
            if (status !in 200..299) throw SpeechHttpException(status)
            return parse(conn.inputStream.use { it.readBytes() }.toString(Charsets.UTF_8))
        } finally {
            connection = null
        }
    }

    override fun abort() {
        aborted = true
        connection?.disconnect()
    }
}
