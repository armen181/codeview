package com.codeview.codeview

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Log

/**
 * The servers in the launcher (a long press on codeview's icon; Dart:
 * lib/platform/server_shortcuts.dart). A shortcut carries the server's id
 * only; codeview knows the rest.
 */
object ServerShortcuts {
    private const val EXTRA_SERVER = "codeview.serverId"

    /** [servers]: id and name, in the order of the list. */
    fun show(context: Context, servers: List<Pair<String, String>>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return
        val manager = context.getSystemService(ShortcutManager::class.java) ?: return
        try {
            val room = manager.maxShortcutCountPerActivity
            manager.dynamicShortcuts = servers.take(room).mapIndexed { rank, (id, name) ->
                ShortcutInfo.Builder(context, id)
                    .setShortLabel(name.ifBlank { "Server" })
                    .setIcon(Icon.createWithResource(context, R.mipmap.ic_launcher))
                    .setRank(rank)
                    .setIntent(
                        // The running codeview gets it (onNewIntent): its
                        // pages and the VPN stay.
                        Intent(Intent.ACTION_VIEW)
                            .setClass(context, MainActivity::class.java)
                            .addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
                            )
                            .putExtra(EXTRA_SERVER, id),
                    )
                    .build()
            }
        } catch (e: RuntimeException) {
            // The launcher's list is not worth more than a line.
            Log.w("ServerShortcuts", "not shown: ${e.javaClass.simpleName}")
        }
    }

    /**
     * The server [intent] asks for, once: Android hands the same intent to
     * the activity again when it comes back from the recent apps.
     */
    fun take(intent: Intent?): String? {
        if (intent == null) return null
        val id = intent.getStringExtra(EXTRA_SERVER)
        intent.removeExtra(EXTRA_SERVER)
        val again = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        return if (again) null else id
    }
}
