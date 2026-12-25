package org.localsend.localsend_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Automatically resumes [AutoSyncKeepAliveService] after device reboot or app update
 * whenever the user has previously configured auto photo sync.
 */
class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (
            action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == "android.intent.action.QUICKBOOT_POWERON"
        ) {
            if (AutoSyncKeepAliveService.isEnabled(context)) {
                AutoSyncKeepAliveService.startServiceCompat(context)
            }
        }
    }
}
