package mihon.feature.media.download

import android.app.Notification
import android.app.PendingIntent
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadManager
import androidx.media3.exoplayer.offline.DownloadNotificationHelper
import androidx.media3.exoplayer.offline.DownloadService
import androidx.media3.exoplayer.scheduler.PlatformScheduler
import androidx.media3.exoplayer.scheduler.Scheduler
import eu.kanade.tachiyomi.data.notification.Notifications
import mihon.app.di.appGraph

/** Keeps episode downloads running in the background with a progress notification; Media3 does the rest. */
@OptIn(UnstableApi::class)
class MediaDownloadService : DownloadService(Notifications.ID_MEDIA_DOWNLOAD_PROGRESS, UPDATE_INTERVAL_MS) {

    private val notifications by lazy { DownloadNotificationHelper(this, Notifications.CHANNEL_DOWNLOADER_PROGRESS) }

    override fun getDownloadManager(): DownloadManager = applicationContext.appGraph.mediaDownloads.run {
        start()
        manager
    }

    /** Restarts the queue when Wi-Fi (or any network) comes back while the app isn't running. */
    override fun getScheduler(): Scheduler = PlatformScheduler(this, JOB_ID)

    override fun getForegroundNotification(downloads: List<Download>, notMetRequirements: Int): Notification {
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        return notifications.buildProgressNotification(
            this,
            android.R.drawable.stat_sys_download,
            open,
            null,
            downloads,
            notMetRequirements,
        )
    }

    private companion object {
        const val JOB_ID = 0x5D0A
        const val UPDATE_INTERVAL_MS = 1_000L
    }
}
