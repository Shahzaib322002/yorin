package mihon.feature.media.tracking

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import eu.kanade.tachiyomi.util.system.workManager
import kotlinx.coroutines.CancellationException
import logcat.LogPriority
import mihon.app.di.appGraph
import tachiyomi.core.common.util.system.logcat
import java.util.concurrent.TimeUnit

/** Sends the offline queue once the network is back, and pulls library entries from the trackers twice a day. */
class MediaTrackingWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val manager = applicationContext.appGraph.mediaTrackingManager
        return try {
            val next = manager.drainQueue()
            if (inputData.getBoolean(KEY_PULL, false)) manager.pullLibrary()
            next?.let { scheduleRetry(applicationContext, it, fromWorker = true) }
            Result.success()
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            logcat(LogPriority.WARN, e) { "Anime tracking sync failed" }
            Result.retry()
        }
    }

    companion object {
        private const val TAG = "MediaTracking"
        private const val WORK_RETRY = "MediaTracking-retry"
        private const val WORK_PERIODIC = "MediaTracking-periodic"
        private const val KEY_PULL = "pull"

        private val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        /**
         * Runs the queue at [at] (epoch ms), once there is a network. From inside the worker it is appended, since
         * replacing the running work would cancel it.
         */
        fun scheduleRetry(context: Context, at: Long, fromWorker: Boolean = false) {
            val delay = (at - System.currentTimeMillis()).coerceAtLeast(0)
            val request = OneTimeWorkRequestBuilder<MediaTrackingWorker>()
                .setInitialDelay(delay, TimeUnit.MILLISECONDS)
                .setConstraints(constraints)
                .addTag(TAG)
                .build()
            val policy = if (fromWorker) ExistingWorkPolicy.APPEND_OR_REPLACE else ExistingWorkPolicy.REPLACE
            context.workManager.enqueueUniqueWork(WORK_RETRY, policy, request)
        }

        /** The twice-daily two-way pull, while the media feature is on. */
        fun setupTask(context: Context) {
            if (!context.appGraph.mediaPreferences.enabled.get()) {
                context.workManager.cancelUniqueWork(WORK_PERIODIC)
                return
            }
            val request = PeriodicWorkRequestBuilder<MediaTrackingWorker>(12, TimeUnit.HOURS, 2, TimeUnit.HOURS)
                .setConstraints(constraints)
                .setInputData(workDataOf(KEY_PULL to true))
                .addTag(TAG)
                .build()
            context.workManager.enqueueUniquePeriodicWork(WORK_PERIODIC, ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}
