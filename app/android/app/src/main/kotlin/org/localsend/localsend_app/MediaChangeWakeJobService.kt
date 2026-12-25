package org.localsend.localsend_app

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.provider.MediaStore
import android.util.Log

/**
 * OS-level [JobService] triggered by Android's [JobScheduler] whenever a new photo
 * or video is inserted into [MediaStore].
 *
 * Even if ColorOS / Android 15 freezes our app's cgroup in the background,
 * `system_server` unfreezes the process to run this job whenever the user takes a
 * photo or records a video, letting [AutoSyncKeepAliveService] announce on Wi-Fi
 * and serve the new file to the paired Windows PC.
 */
class MediaChangeWakeJobService : JobService() {

    companion object {
        private const val TAG = "MediaChangeWakeJob"
        private const val JOB_ID = 53320

        fun schedule(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
            val appCtx = context.applicationContext
            val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
            try {
                val component = ComponentName(appCtx, MediaChangeWakeJobService::class.java)
                val builder = JobInfo.Builder(JOB_ID, component)
                    .addTriggerContentUri(
                        JobInfo.TriggerContentUri(
                            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                            JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS,
                        )
                    )
                    .addTriggerContentUri(
                        JobInfo.TriggerContentUri(
                            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                            JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS,
                        )
                    )
                    .setTriggerContentUpdateDelay(1500L)
                    .setTriggerContentMaxDelay(5000L)
                scheduler.schedule(builder.build())
            } catch (e: Exception) {
                Log.w(TAG, "Failed to schedule MediaChangeWakeJobService: ${e.message}")
            }
        }
    }

    override fun onStartJob(params: JobParameters?): Boolean {
        if (AutoSyncKeepAliveService.isEnabled(applicationContext)) {
            AutoSyncKeepAliveService.wakeAndAnnounce(applicationContext)
            // Re-arm immediately so future photos also trigger this job.
            schedule(applicationContext)
        }
        jobFinished(params, false)
        return false
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        if (AutoSyncKeepAliveService.isEnabled(applicationContext)) {
            schedule(applicationContext)
        }
        return false
    }
}
