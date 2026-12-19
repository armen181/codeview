package com.codeview.codeview

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Process

/**
 * Restarts codeview: runs in its own process (":restart"), makes sure the
 * app's process is gone, then starts the app again and ends itself.
 *
 * Used to drop webview connections stuck after a VPN connect — only a new
 * process drops them (Dart: lib/vpn/stuck_pages.dart). The VPN engine runs
 * inside the app's process, so it goes down too and reconnects when the
 * app starts (the VPN switch is still on).
 */
class RestartActivity : Activity() {
    companion object {
        private const val EXTRA_PID = "pid"

        /** Called in the app's process: hands over, then ends the process. */
        fun restart(activity: Activity) {
            activity.startActivity(
                Intent(activity, RestartActivity::class.java)
                    .putExtra(EXTRA_PID, Process.myPid())
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            activity.finishAffinity()
            Runtime.getRuntime().exit(0)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val pid = intent.getIntExtra(EXTRA_PID, -1)
        if (pid > 0 && pid != Process.myPid()) Process.killProcess(pid)
        packageManager.getLaunchIntentForPackage(packageName)?.let {
            startActivity(
                it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
            )
        }
        finish()
        Runtime.getRuntime().exit(0)
    }
}
