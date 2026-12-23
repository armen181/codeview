package com.codeview.codeview

import kotlin.math.log10
import kotlin.math.sqrt

private const val QUIET_DB = -50.0
private const val LOUD_DB = -10.0

/**
 * How loud [size] bytes of [pcm] (16 bit, little endian) are, from 0
 * (silence, a quiet room) to 1 (a loud voice). By decibels, like the ear.
 */
fun audioLevel(pcm: ByteArray, size: Int): Double {
    val samples = size / 2
    if (samples == 0) return 0.0
    var sum = 0.0
    for (i in 0 until samples) {
        val sample = (pcm[2 * i].toInt() and 0xff) or (pcm[2 * i + 1].toInt() shl 8)
        sum += sample.toDouble() * sample
    }
    val volume = sqrt(sum / samples) / Short.MAX_VALUE
    if (volume <= 0.0) return 0.0
    return ((20 * log10(volume) - QUIET_DB) / (LOUD_DB - QUIET_DB)).coerceIn(0.0, 1.0)
}
