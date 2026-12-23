package com.codeview.codeview

import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel

/**
 * Actions from the VPN engine's own notification (the one with the speed;
 * Dart: lib/vpn/vpn_notification.dart).
 *
 * The engine's Disconnect button targets `de.blinkt.openvpn.DisconnectVPNActivity`,
 * which the app never declared — the tap did nothing. The manifest now
 * declares an ALIAS with exactly that name, pointing at
 * [VpnDisconnectActivity], which switches the VPN off through the app: the
 * drawer switch's path, so auto-reconnect stays off. With the app's UI
 * gone, it stops the engine directly and turns the VPN setting off for the
 * next launch.
 */
object VpnNotificationActions {
    private const val TAG = "VpnNotificationActions"

    /** The Dart side, while the app's UI (FlutterEngine) is alive. */
    @Volatile
    var dartChannel: MethodChannel? = null

    fun disconnect(context: Context) {
        val channel = dartChannel
        if (channel != null) {
            Log.i(TAG, "Disconnect via the app (drawer-switch path)")
            Handler(Looper.getMainLooper()).post { channel.invokeMethod("disconnect", null) }
            return
        }
        Log.i(TAG, "Disconnect without the app UI: stopping the engine directly")
        try {
            context.startService(
                Intent("de.blinkt.openvpn.DISCONNECT_VPN")
                    .setClassName(context, "de.blinkt.openvpn.core.OpenVPNService"),
            )
        } catch (e: Exception) {
            Log.w(TAG, "direct VPN disconnect failed", e)
        }
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .edit()
            .putBoolean("flutter.vpnEnabled", false)
            .apply()
    }

    /**
     * Removes what an earlier build added: its own "VPN connected"
     * notification and channel (the engine's speed notification is the
     * one to keep).
     */
    fun removeLegacy(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        nm.cancel(4711)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.deleteNotificationChannel("codeview_vpn")
        }
    }
}

/** The VPN plugin's request code for Android's "allow this VPN?" question. */
private const val VPN_PERMISSION_REQUEST = 24

/**
 * Whether an activity result is a "no" to Android's VPN question. The plugin
 * reports nothing then, so the app would wait for a connection forever.
 */
fun isVpnPermissionDenied(requestCode: Int, resultCode: Int): Boolean =
    requestCode == VPN_PERMISSION_REQUEST && resultCode != Activity.RESULT_OK

/**
 * Target of the `de.blinkt.openvpn.DisconnectVPNActivity` alias: the VPN
 * notification's Disconnect. Invisible; disconnects and closes at once.
 */
class VpnDisconnectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        VpnNotificationActions.disconnect(applicationContext)
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
