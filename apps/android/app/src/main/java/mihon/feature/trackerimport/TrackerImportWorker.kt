package mihon.feature.trackerimport

import android.content.Context
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkerParameters
import eu.kanade.tachiyomi.data.notification.Notifications
import eu.kanade.tachiyomi.util.system.cancelNotification
import eu.kanade.tachiyomi.util.system.notificationBuilder
import eu.kanade.tachiyomi.util.system.notify
import eu.kanade.tachiyomi.util.system.setForegroundSafely
import eu.kanade.tachiyomi.util.system.workManager
import mihon.app.di.appGraph
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import mihon.icons.materialsymbols.R as MaterialSymbolsR

/** Runs Import from trackers in the background, with a progress notification and a summary when done. */
class TrackerImportWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    private fun progress(done: Int, total: Int, title: String?): NotificationCompat.Builder =
        applicationContext.notificationBuilder(Notifications.CHANNEL_COMMON) {
            setSmallIcon(MaterialSymbolsR.drawable.rounded_refresh)
            setContentTitle(applicationContext.stringResource(MR.strings.tracker_import_title))
            title?.let(::setContentText)
            setProgress(total, done, total == 0)
            setOngoing(true)
            setOnlyAlertOnce(true)
        }

    override suspend fun getForegroundInfo(): ForegroundInfo = ForegroundInfo(
        NOTIFICATION_ID,
        progress(0, 0, null).build(),
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0,
    )

    override suspend fun doWork(): Result {
        setForegroundSafely()
        val manager = applicationContext.appGraph.trackerImportManager
        try {
            manager.run { done, total, title ->
                applicationContext.notify(NOTIFICATION_ID, progress(done, total, title).build())
            }
        } finally {
            applicationContext.cancelNotification(NOTIFICATION_ID)
        }
        val results = (manager.phase.value as? TrackerImportManager.Phase.Done)?.results.orEmpty()
        applicationContext.notify(NOTIFICATION_DONE_ID, Notifications.CHANNEL_COMMON) {
            setSmallIcon(MaterialSymbolsR.drawable.rounded_refresh)
            setContentTitle(applicationContext.stringResource(MR.strings.tracker_import_done))
            setContentText(
                applicationContext.stringResource(
                    MR.strings.tracker_import_summary,
                    results.count { it.outcome == ImportOutcome.ADDED },
                    results.count { it.outcome == ImportOutcome.LINKED },
                    results.count { it.outcome == ImportOutcome.NOT_FOUND },
                ),
            )
            setAutoCancel(true)
        }
        return Result.success()
    }

    companion object {
        private const val WORK_NAME = "TrackerImport"
        private const val NOTIFICATION_ID = -1301
        private const val NOTIFICATION_DONE_ID = -1302

        fun start(context: Context) {
            val request = OneTimeWorkRequestBuilder<TrackerImportWorker>().build()
            context.workManager.enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.KEEP, request)
        }
    }
}
