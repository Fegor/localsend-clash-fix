package org.localsend.localsend_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock

/**
 * Lightweight Wi-Fi-only AlarmManager heartbeat receiver.
 *
 * On Android 15 / ColorOS 15 (Hans cgroup freezer), idle background threads can be
 * frozen while the app is off-screen. Delivering an `AllowWhileIdle` alarm forces
 * `system_server` to unfreeze our process briefly, re-verify the `:53318` server
 * socket, and send a LAN multicast heartbeat while connected to Wi-Fi.
 *
 * Automatically cancelled whenever Wi-Fi disconnects so outside battery drain is zero.
 */
class KeepAliveAlarmReceiver : BroadcastReceiver() {

    companion object {
        private const val ACTION_HEARTBEAT = "org.localsend.localsend_app.ACTION_KEEPALIVE_HEARTBEAT"
        private const val REQUEST_CODE = 53321
        private const val INTERVAL_MS = 45_000L

        private fun createPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context.applicationContext, KeepAliveAlarmReceiver::class.java).apply {
                action = ACTION_HEARTBEAT
            }
            return PendingIntent.getBroadcast(
                context.applicationContext,
                REQUEST_CODE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        fun scheduleNext(context: Context) {
            val am = context.applicationContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val pi = createPendingIntent(context)
            val triggerAt = SystemClock.elapsedRealtime() + INTERVAL_MS
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                } else {
                    am.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                }
            } catch (_: Exception) {
            }
        }

        fun cancel(context: Context) {
            val am = context.applicationContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            try {
                am.cancel(createPendingIntent(context))
            } catch (_: Exception) {
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        if (!AutoSyncKeepAliveService.isEnabled(context)) {
            cancel(context)
            return
        }
        AutoSyncKeepAliveService.wakeAndAnnounce(context)
    }
}
