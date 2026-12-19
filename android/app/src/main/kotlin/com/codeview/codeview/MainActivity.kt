package com.codeview.codeview

import android.Manifest
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.content.pm.PackageManager
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.view.WindowInsets
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val metricsChannel = "codeview/metrics"
    private val speechChannel = "codeview/speech"
    private val vpnChannel = "codeview/vpn"
    private val displayChannel = "codeview/display"
    private val vpnNotificationChannel = "codeview/vpn-notification"
    private val secretsChannel = "codeview/secrets"
    private val keepAliveChannel = "codeview/keepalive"
    private val appChannel = "codeview/app"

    /** This activity's link for the VPN notification's Disconnect. */
    private var vpnNotificationDart: MethodChannel? = null
    private var pendingVpnPickResult: MethodChannel.Result? = null
    private val openVpnPickRequestCode = 5521

    private var speechChannelRef: MethodChannel? = null
    private var speechClient: GoogleSpeechClient? = null
    private var speechPendingPermissionResult: MethodChannel.Result? = null
    private val speechMainHandler = Handler(Looper.getMainLooper())
    private var speechWatchdog: Runnable? = null
    private var speechSessionDone = true

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // An earlier build posted its own "VPN connected" notification:
        // the engine's speed notification is the one to keep.
        VpnNotificationActions.removeLegacy(this)
        // Draw behind the display cutout (camera punch-hole) so immersive
        // fullscreen uses every pixel — without this Android letterboxes
        // the window below the cutout and the top strip stays black.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        // ...and keep the cutout out of the WebViews' insets, or pages that
        // pad by env(safe-area-inset-top) leave a black strip under the
        // camera (Galaxy Fold cover screen). See WebViewCutoutInsets.
        val flutterView = findViewById<android.view.View>(FLUTTER_VIEW_ID)
        if (flutterView is android.view.ViewGroup) {
            WebViewCutoutInsets.install(flutterView)
        } else {
            android.util.Log.w("MainActivity", "FlutterView not found; cutout insets not stripped")
        }
        // Let left-edge swipes reach the app's drawer strip instead of the
        // system back gesture (gesture navigation). The excluded rect must
        // match the width of the app's edge-swipe strip (48dp). Horizontal
        // edge exclusion is honored from API 30+; on older versions the
        // strip is still reachable by swiping slightly inside the edge.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.decorView.post {
                val width = (48 * resources.displayMetrics.density).toInt()
                val height = window.decorView.height
                window.decorView.setSystemGestureExclusionRects(
                    listOf(Rect(0, 0, width, height)),
                )
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // Only drop the link if it is still THIS activity's: when two
        // instances briefly coexist (e.g. two launches at once), the old
        // one's teardown must not cut the live one — the notification's
        // Disconnect would then bypass the app and auto-reconnect.
        val mine = vpnNotificationDart
        if (mine != null && VpnNotificationActions.dartChannel === mine) {
            VpnNotificationActions.dartChannel = null
        }
        vpnNotificationDart = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Disconnect on the VPN's (speed) notification reaches Dart through
        // this channel (see VpnNotificationActions).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, vpnNotificationChannel)
            .also {
                vpnNotificationDart = it
                VpnNotificationActions.dartChannel = it
            }

        // Small secrets (the remembered GoProxy admin password), encrypted
        // with a Keystore key — see SecretBox.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, secretsChannel)
            .setMethodCallHandler { call, result ->
                val value = call.arguments as? String
                when {
                    value == null -> result.notImplemented()
                    call.method == "seal" -> try {
                        result.success(SecretBox.seal(value))
                    } catch (e: Exception) {
                        result.error("seal", e.javaClass.simpleName, null)
                    }
                    call.method == "open" -> result.success(SecretBox.open(value))
                    else -> result.notImplemented()
                }
            }

        // Restart the app (connections stuck after a VPN connect; Dart:
        // lib/platform/app_restart.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, appChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "restart") {
                    result.success(null)
                    Handler(Looper.getMainLooper()).post { RestartActivity.restart(this) }
                } else {
                    result.notImplemented()
                }
            }

        // An open Remote PC terminal keeps the app running in the background
        // (KeepAliveService; Dart: lib/platform/keep_alive.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, keepAliveChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> try {
                        KeepAliveService.start(this, call.arguments as? String ?: "Terminal open")
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("start", e.javaClass.simpleName, null)
                    }
                    "stop" -> {
                        KeepAliveService.stop(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Settings > Display > Keep screen awake. FLAG_KEEP_SCREEN_ON only
        // holds while this window is visible: closing the app or moving it
        // to the background lets the device sleep normally again.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, displayChannel)
            .setMethodCallHandler { call, result ->
                if (call.method != "setKeepScreenOn") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (call.arguments == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, metricsChannel)
            .setMethodCallHandler { call, result ->
                if (call.method != "getMetrics") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                // /proc/stat sampling and the 300ms delta window are slow
                // — run them off the platform thread so the UI never
                // stalls on the per-second poll.
                Thread {
                    val metrics = readMetrics()
                    runOnUiThread { result.success(metrics) }
                }.start()
            }

        // Push-to-talk speech recognition, ONLINE ONLY, via Google's free
        // speech endpoints (GoogleSpeechClient) — no dependency on the
        // device's recognition service, so it works on any Android
        // device with internet. Dart drives the session via start/stop/
        // done; results and errors stream back as events on the same
        // channel (onListening/onPartial/onResult/onError).
        speechChannelRef = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            speechChannel,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(true)
                    "requestPermission" -> requestRecordAudioPermission(result)
                    // Device-independent: the curated language list lives
                    // in Dart (the endpoint supports any BCP-47 tag).
                    "supportedLanguages" -> result.success(emptyMap<String, String>())
                    "start" -> startSpeech(
                        call.argument<List<String>>("languages") ?: emptyList(),
                        result,
                    )
                    "stop" -> {
                        stopSpeech()
                        result.success(null)
                    }
                    "playClick" -> {
                        playClick(call.argument<Double>("volume") ?: 0.5)
                        result.success(null)
                    }
                    // Dart finished inserting the recognized text — the
                    // keyboard may behave normally again.
                    "done" -> {
                        restoreSoftInputMode()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        // OpenVPN profile import: opens the system file picker and returns
        // the .ovpn content (Dart stores it and connects with it).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            vpnChannel,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickProfile" -> {
                    pendingVpnPickResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                    }
                    startActivityForResult(intent, openVpnPickRequestCode)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != openVpnPickRequestCode) return
        val result = pendingVpnPickResult
        pendingVpnPickResult = null
        if (result == null) return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(mapOf("ok" to false))
            return
        }
        try {
            val content = contentResolver
                .openInputStream(uri)
                ?.readBytes()
                ?.toString(Charsets.UTF_8)
                ?: ""
            val name = uri.lastPathSegment ?: "profile.ovpn"
            result.success(mapOf("ok" to true, "config" to content, "name" to name))
        } catch (_: Exception) {
            result.success(mapOf("ok" to false))
        }
    }

    // ---- Microphone permission ------------------------------------------

    private fun requestRecordAudioPermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        speechPendingPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.RECORD_AUDIO),
            REQUEST_RECORD_AUDIO,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_RECORD_AUDIO) return
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        speechPendingPermissionResult?.success(granted)
        speechPendingPermissionResult = null
    }

    // ---- Speech session --------------------------------------------------

    private fun startSpeech(
        languages: List<String>,
        result: MethodChannel.Result,
    ) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(mapOf("ok" to false, "error" to "permission"))
            return
        }
        // The keyboard must NEVER appear during dictation: hide it now and
        // keep the window's soft-input mode pinned to hidden until Dart
        // calls 'done' after inserting the text.
        window.setSoftInputMode(
            WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN or
                WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        )
        hideSoftInput()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.hide(WindowInsets.Type.ime())
        }

        speechSessionDone = false
        rearmSpeechWatchdog()

        val client = GoogleSpeechClient(
            emitEvent = { method, argument ->
                // Events arrive from the client's worker threads — deliver
                // on the main thread, like the old recognizer did.
                speechMainHandler.post {
                    when (method) {
                        "onResult", "onError" -> {
                            if (!speechSessionDone) {
                                speechSessionDone = true
                                speechWatchdog?.let(speechMainHandler::removeCallbacks)
                                speechWatchdog = null
                                speechClient = null
                                if (method == "onResult") {
                                    // Keyboard stays suppressed until Dart
                                    // calls 'done' after inserting the text.
                                    finishSpeech(restoreKeyboard = false)
                                } else {
                                    finishSpeech(restoreKeyboard = true)
                                }
                            }
                        }
                    }
                    speechChannelRef?.invokeMethod(method, argument)
                }
            },
            onHeartbeat = {
                // Probe loop ticked — the user is still holding. Roll the
                // failsafe deadline forward so long dictation is never cut
                // off; only a stuck session (probes stopped) times out.
                speechMainHandler.post {
                    if (!speechSessionDone) rearmSpeechWatchdog()
                }
            },
        )
        speechClient = client
        client.start(languages)
        result.success(mapOf("ok" to true))
    }

    private fun stopSpeech() {
        // The user released — the batch flow (with its own connect/read
        // timeouts) ends the session and emits the result. The watchdog
        // must NOT fire during the final upload: a slow response would
        // otherwise cancel the session and drop the recognized text.
        speechWatchdog?.let(speechMainHandler::removeCallbacks)
        speechWatchdog = null
        speechClient?.stop()
    }

    /**
     * Arms the stuck-session failsafe: fires SESSION_TIMEOUT_MS after the
     * last probe heartbeat, cancelling a session that is no longer being
     * driven (user released without Dart stopping it, or the app hung).
     */
    private fun rearmSpeechWatchdog() {
        speechWatchdog?.let(speechMainHandler::removeCallbacks)
        speechWatchdog = Runnable {
            if (!speechSessionDone) {
                speechClient?.cancel()
                speechClient = null
                finishSpeech(restoreKeyboard = true)
                speechChannelRef?.invokeMethod("onError", "timeout")
            }
        }
        speechMainHandler.postDelayed(speechWatchdog!!, SESSION_TIMEOUT_MS)
    }

    /** Destroys the session; optionally lets the keyboard behave again. */
    private fun finishSpeech(restoreKeyboard: Boolean) {
        speechSessionDone = true
        speechWatchdog?.let(speechMainHandler::removeCallbacks)
        speechWatchdog = null
        if (restoreKeyboard) restoreSoftInputMode()
    }

    private fun restoreSoftInputMode() {
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
    }

    private fun hideSoftInput() {
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        imm.hideSoftInputFromWindow(window.decorView.windowToken, 0)
    }

    /**
     * Plays a short synthesized click at [volume] (0..1) — the PTT
     * press/release feedback. A real tone is used instead of the system
     * touch sound, which is often muted on devices.
     */
    private fun playClick(volume: Double) {
        Thread {
            try {
                val sampleRate = 44100
                val durationMs = 70
                val n = sampleRate * durationMs / 1000
                val pcm = ShortArray(n)
                for (i in 0 until n) {
                    val t = i.toDouble() / sampleRate
                    val envelope = Math.exp(-t * 55.0)
                    val v = Math.sin(2.0 * Math.PI * 1100.0 * t) * envelope
                    pcm[i] = (v * Short.MAX_VALUE * volume).toInt().toShort()
                }
                val track = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(sampleRate)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(n * 2)
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .build()
                track.write(pcm, 0, n)
                track.play()
                Thread.sleep(140)
                track.release()
            } catch (_: Exception) {
            }
        }.start()
    }

    // ---- Metrics ----------------------------------------------------------

    /** CPU% + RAM snapshot as the map the Dart side expects. */
    private fun readMetrics(): Map<String, Any> {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mem = ActivityManager.MemoryInfo()
        am.getMemoryInfo(mem)
        val app = Debug.MemoryInfo()
        Debug.getMemoryInfo(app)
        return mapOf(
            "cpuPercent" to cpuPercent(),
            "totalRamMb" to mem.totalMem / 1024 / 1024,
            "usedRamMb" to (mem.totalMem - mem.availMem) / 1024 / 1024,
            "appRamMb" to app.totalPss / 1024,
        )
    }

    /** CPU utilization over a ~300ms window, from /proc/stat deltas. */
    private fun cpuPercent(): Double {
        val first = readCpuTicks() ?: return 0.0
        try {
            Thread.sleep(300)
        } catch (_: InterruptedException) {
            return 0.0
        }
        val second = readCpuTicks() ?: return 0.0
        val total = second.total - first.total
        val idle = second.idle - first.idle
        if (total <= 0 || idle < 0) return 0.0
        return 100.0 * (1.0 - idle.toDouble() / total.toDouble())
    }

    private data class CpuTicks(val total: Long, val idle: Long)

    /** Total and idle jiffies from /proc/stat (or null when unavailable). */
    private fun readCpuTicks(): CpuTicks? {
        return try {
            val line =
                File("/proc/stat").readLines().firstOrNull { it.startsWith("cpu ") }
                    ?: return null
            val parts = line.split(Regex("\\s+")).drop(1).mapNotNull { it.toLongOrNull() }
            if (parts.size < 4) return null
            // idle = idle + iowait (both are non-busy time).
            val idle = parts[3] + (parts.getOrElse(4) { 0L })
            CpuTicks(parts.sum(), idle)
        } catch (_: Exception) {
            null
        }
    }

    private companion object {
        const val REQUEST_RECORD_AUDIO = 4471
        /**
         * Stuck-session failsafe budget, NOT a dictation length cap. Armed
         * at start and rolled forward on every probe heartbeat (~1s) while
         * the user holds the button; cancelled on release. It only fires
         * when a session stops being driven (probes stopped) — an active
         * long dictation never times out.
         */
        const val SESSION_TIMEOUT_MS = 25000L
    }
}
