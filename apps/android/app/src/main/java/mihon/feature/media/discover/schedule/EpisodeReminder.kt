package mihon.feature.media.discover.schedule

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import eu.kanade.tachiyomi.R
import eu.kanade.tachiyomi.data.notification.Notifications
import eu.kanade.tachiyomi.ui.main.MainActivity
import eu.kanade.tachiyomi.util.system.notify
import eu.kanade.tachiyomi.util.system.workManager
import mihon.app.di.appGraph
import mihon.feature.media.discover.AiringEntry
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.i18n.MR
import java.util.concurrent.TimeUnit

/** "Remind me": a local notification when an episode airs, scheduled with WorkManager. */
object EpisodeReminder {

    private const val KEY_TITLE = "title"
    private const val KEY_EPISODE = "episode"
    private const val KEY_ID = "key"

    /** Turns the reminder for [entry] on or off; returns whether it is now on. */
    fun toggle(context: Context, entry: AiringEntry): Boolean {
        val preferences = context.appGraph.discoverPreferences
        val key = ScheduleModel.reminderKey(entry)
        val current = preferences.reminders.get()
        if (key in current) {
            context.workManager.cancelUniqueWork(workName(key))
            preferences.reminders.set(current - key)
            return false
        }
        val delay = (entry.airingAtMs - System.currentTimeMillis()).coerceAtLeast(0)
        val request = OneTimeWorkRequestBuilder<EpisodeReminderWorker>()
            .setInitialDelay(delay, TimeUnit.MILLISECONDS)
            .setInputData(workDataOf(KEY_TITLE to entry.media.title, KEY_EPISODE to entry.episode, KEY_ID to key))
            .build()
        context.workManager.enqueueUniqueWork(workName(key), ExistingWorkPolicy.REPLACE, request)
        // Keys of episodes that aired long ago are dropped here so the set stays small.
        preferences.reminders.set(current.toList().takeLast(MAX_KEPT).toSet() + key)
        return true
    }

    private fun workName(key: String) = "episode-reminder:$key"

    private const val MAX_KEPT = 200

    class EpisodeReminderWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
        override suspend fun doWork(): Result {
            val title = inputData.getString(KEY_TITLE) ?: return Result.success()
            val episode = inputData.getInt(KEY_EPISODE, 0)
            val key = inputData.getString(KEY_ID).orEmpty()
            val context = applicationContext
            val hide = context.appGraph.securityPreferences.hideNotificationContent.get()
            context.notify(key.hashCode(), Notifications.CHANNEL_NEW_CHAPTERS) {
                setContentTitle(context.stringResource(MR.strings.schedule_reminder_title, episode))
                setContentText(if (hide) null else title)
                setSmallIcon(R.drawable.ic_shiori)
                priority = NotificationCompat.PRIORITY_HIGH
                setContentIntent(openApp(context))
                setAutoCancel(true)
            }
            val preferences = context.appGraph.discoverPreferences
            preferences.reminders.set(preferences.reminders.get() - key)
            return Result.success()
        }

        private fun openApp(context: Context): PendingIntent = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
