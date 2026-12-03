package mihon.feature.media.update

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkerParameters
import eu.kanade.tachiyomi.R
import eu.kanade.tachiyomi.data.notification.Notifications
import eu.kanade.tachiyomi.ui.main.MainActivity
import eu.kanade.tachiyomi.util.system.isRunning
import eu.kanade.tachiyomi.util.system.notificationBuilder
import eu.kanade.tachiyomi.util.system.notify
import eu.kanade.tachiyomi.util.system.workManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import logcat.LogPriority
import mihon.app.di.appGraph
import mihon.feature.media.runtime.MediaOptions
import mihon.feature.media.runtime.MediaProvider
import mihon.feature.titles.titleKind
import shiori.domain.media.model.Media
import shiori.domain.media.model.MediaEpisode
import shiori.domain.media.model.MediaExternalId
import shiori.domain.media.model.MediaSources
import tachiyomi.core.common.Constants
import tachiyomi.core.common.i18n.pluralStringResource
import tachiyomi.core.common.i18n.stringResource
import tachiyomi.core.common.util.system.logcat
import tachiyomi.domain.library.service.LibraryPreferences.Companion.DEVICE_CHARGING
import tachiyomi.domain.library.service.LibraryPreferences.Companion.DEVICE_NETWORK_NOT_METERED
import tachiyomi.domain.library.service.LibraryPreferences.Companion.DEVICE_ONLY_ON_WIFI
import tachiyomi.i18n.MR
import java.util.concurrent.TimeUnit

/**
 * Refreshes the episode lists of library anime and shows from their sources, on the manga library's schedule and
 * restrictions. New episodes (never those of a title's first sync) feed Recents › Updates, the library badges and,
 * when the new-chapter notification channel is on, a notification.
 */
class MediaUpdateJob(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val graph = applicationContext.appGraph
        if (!graph.mediaPreferences.enabled.get()) return Result.success()
        if (tags.contains(WORK_NAME_AUTO) && applicationContext.workManager.isRunning(WORK_NAME_MANUAL)) {
            return Result.retry()
        }
        val manager = graph.mediaSourceManager
        val repository = graph.mediaRepository
        val sync = graph.mediaSync
        val preferences = graph.mediaPreferences
        manager.start()
        val now = System.currentTimeMillis()
        val updates = mutableListOf<Pair<Media, List<MediaEpisode>>>()
        val perSource = graph.mediaRepository.getFavorites().groupBy { it.sourceId }
        val parallel = Semaphore(SOURCES_IN_PARALLEL)
        coroutineScope {
            perSource.map { (sourceId, entries) ->
                async {
                    parallel.withPermit {
                        val host = manager.source(sourceId)
                        // AniList-backed titles (opened from the catalog) get their newly aired episodes too.
                        val provider: MediaProvider = host
                            ?: graph.aniListAnimeProvider.takeIf { sourceId == MediaSources.ANILIST_ID }
                            ?: return@withPermit
                        // One title at a time per source, like the manga update: sources rate-limit.
                        for (media in entries) {
                            try {
                                val key = "${media.sourceId}|${media.url}"
                                val options = MediaOptions(
                                    category = preferences.preferredCategory(key).get().ifBlank { null },
                                )
                                val detail = provider.getDetail(media.url, options)
                                val remote = detail.episodes.ifEmpty {
                                    if (host != null && "getEpisodes" in host.description.methods) {
                                        host.getEpisodes(media.url, options)
                                    } else {
                                        emptyList()
                                    }
                                }
                                if (remote.isEmpty()) continue
                                val fresh = sync.syncEpisodes(media.id, remote, now)
                                repository.update(media.copy(lastUpdate = now))
                                listOfNotNull(
                                    detail.malId?.let { "mal" to it.toString() },
                                    detail.anilistId?.let { "anilist" to it.toString() },
                                ).forEach { (provider, id) ->
                                    repository.upsertExternalId(MediaExternalId(media.id, provider, id))
                                }
                                if (fresh.isNotEmpty()) synchronized(updates) { updates += media to fresh }
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                logcat(LogPriority.WARN, e) { "Media update: ${media.title} failed" }
                            }
                        }
                    }
                }
            }.awaitAll()
        }
        if (updates.isNotEmpty() && notificationsOn()) notify(updates)
        return Result.success()
    }

    /** Media follows the manga "new chapters" switch: the same channel, so one toggle covers both. */
    private fun notificationsOn(): Boolean {
        val manager = NotificationManagerCompat.from(applicationContext)
        if (!manager.areNotificationsEnabled()) return false
        val channel = manager.getNotificationChannel(Notifications.CHANNEL_NEW_CHAPTERS) ?: return true
        return channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun notify(updates: List<Pair<Media, List<MediaEpisode>>>) {
        val context = applicationContext
        val titleAliases = context.appGraph.titleAliases
        fun Media.shownTitle() = titleAliases.display(title, titleKind)
        val hide = context.appGraph.securityPreferences.hideNotificationContent.get()
        val total = updates.sumOf { it.second.size }
        context.notify(ID_NEW_EPISODES, Notifications.CHANNEL_NEW_CHAPTERS) {
            setContentTitle(context.stringResource(MR.strings.media_notification_new_episodes))
            setContentText(
                if (updates.size == 1 && !hide) {
                    updates.first().first.shownTitle()
                } else {
                    context.pluralStringResource(MR.plurals.media_notification_new_episodes_summary, total, total)
                },
            )
            if (!hide && updates.size > 1) {
                setStyle(
                    NotificationCompat.BigTextStyle().bigText(
                        updates.joinToString("\n") {
                            it.first.shownTitle()
                        },
                    ),
                )
            }
            setSmallIcon(R.drawable.ic_shiori)
            setGroup(GROUP_NEW_EPISODES)
            setGroupSummary(true)
            setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
            priority = NotificationCompat.PRIORITY_HIGH
            setContentIntent(openIntent())
            setAutoCancel(true)
        }
        if (hide) return
        updates.forEach { (media, episodes) ->
            val notification = context.notificationBuilder(Notifications.CHANNEL_NEW_CHAPTERS) {
                setContentTitle(media.shownTitle())
                setContentText(
                    context.pluralStringResource(MR.plurals.media_notification_episodes, episodes.size, episodes.size),
                )
                setSmallIcon(R.drawable.ic_shiori)
                setGroup(GROUP_NEW_EPISODES)
                setContentIntent(openIntent())
                setAutoCancel(true)
            }.build()
            context.notify("media-${media.id}".hashCode(), notification)
        }
    }

    private fun openIntent(): PendingIntent {
        val intent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            action = Constants.SHORTCUT_UPDATES
        }
        return PendingIntent.getActivity(
            applicationContext,
            ID_NEW_EPISODES,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    companion object {
        private const val TAG = "MediaUpdate"
        private const val WORK_NAME_AUTO = "MediaUpdate-auto"
        private const val WORK_NAME_MANUAL = "MediaUpdate-manual"
        private const val SOURCES_IN_PARALLEL = 5
        private const val ID_NEW_EPISODES = -302
        private const val GROUP_NEW_EPISODES = "eu.kanade.tachiyomi.NEW_EPISODES"

        /** Schedules (or cancels) the periodic run from the manga library's interval and restrictions. */
        fun setupTask(context: Context) {
            val graph = context.appGraph
            val preferences = graph.libraryPreferences
            val interval = preferences.autoUpdateInterval.get()
            if (interval <= 0 || !graph.mediaPreferences.enabled.get()) {
                context.workManager.cancelUniqueWork(WORK_NAME_AUTO)
                return
            }
            val restrictions = preferences.autoUpdateDeviceRestrictions.get()
            val networkType = if (DEVICE_NETWORK_NOT_METERED in restrictions) {
                NetworkType.UNMETERED
            } else {
                NetworkType.CONNECTED
            }
            val networkRequest = NetworkRequest.Builder().apply {
                removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                if (DEVICE_ONLY_ON_WIFI in restrictions) addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                if (DEVICE_NETWORK_NOT_METERED in restrictions) {
                    addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                }
            }.build()
            val constraints = Constraints.Builder()
                .setRequiredNetworkRequest(networkRequest, networkType)
                .setRequiresCharging(DEVICE_CHARGING in restrictions)
                .setRequiresBatteryNotLow(true)
                .build()
            val request = PeriodicWorkRequestBuilder<MediaUpdateJob>(
                interval.toLong(),
                TimeUnit.HOURS,
                10,
                TimeUnit.MINUTES,
            )
                .addTag(TAG)
                .addTag(WORK_NAME_AUTO)
                .setConstraints(constraints)
                .setBackoffCriteria(BackoffPolicy.LINEAR, 10, TimeUnit.MINUTES)
                .build()
            context.workManager.enqueueUniquePeriodicWork(WORK_NAME_AUTO, ExistingPeriodicWorkPolicy.UPDATE, request)
        }

        /** Pull to refresh. */
        fun startNow(context: Context) {
            val request = OneTimeWorkRequestBuilder<MediaUpdateJob>()
                .addTag(TAG)
                .addTag(WORK_NAME_MANUAL)
                .build()
            context.workManager.enqueueUniqueWork(WORK_NAME_MANUAL, ExistingWorkPolicy.KEEP, request)
        }

        fun isRunning(context: Context): Flow<Boolean> =
            context.workManager.getWorkInfosByTagFlow(TAG).map { list ->
                list.any {
                    it.state == WorkInfo.State.RUNNING ||
                        (WORK_NAME_MANUAL in it.tags && it.state == WorkInfo.State.ENQUEUED)
                }
            }
    }
}
