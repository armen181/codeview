package com.codeview.codeview

import org.json.JSONException
import org.json.JSONObject

/** One way the service heard a stretch of speech. */
class SpeechAlternative(val transcript: String, val confidence: Double?)

/**
 * The text of a whole answer: of every result its surest alternative (the
 * first when none says how sure it is: the service lists the best one
 * first), joined in order. Null when nothing was understood.
 */
fun joinTranscripts(results: List<List<SpeechAlternative>>): String? =
    results
        .mapNotNull { alternatives ->
            val heard = alternatives.filter { it.transcript.isNotBlank() }
            heard.filter { it.confidence != null }.maxByOrNull { it.confidence!! }
                ?: heard.firstOrNull()
        }
        .joinToString(" ") { it.transcript.trim() }
        .ifEmpty { null }

/** The service's answer: newline-delimited JSON objects with results. */
fun parseSpeechResponse(body: String): String? {
    val results = mutableListOf<List<SpeechAlternative>>()
    for (line in body.lineSequence()) {
        if (line.isBlank()) continue
        try {
            val list = JSONObject(line).optJSONArray("result") ?: continue
            for (i in 0 until list.length()) {
                val alternatives = list.getJSONObject(i).optJSONArray("alternative") ?: continue
                results += (0 until alternatives.length()).map { j ->
                    val item = alternatives.getJSONObject(j)
                    SpeechAlternative(
                        transcript = item.optString("transcript"),
                        confidence = item.optDouble("confidence").takeUnless { it.isNaN() },
                    )
                }
            }
        } catch (_: JSONException) {
            // Not a result line.
        }
    }
    return joinTranscripts(results)
}
