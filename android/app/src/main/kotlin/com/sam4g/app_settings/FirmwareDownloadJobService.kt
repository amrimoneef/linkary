package com.sam4g.app_settings

import android.app.NotificationManager
import android.app.job.JobParameters
import android.app.job.JobService
import android.content.Context
import android.os.Build
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class FirmwareDownloadJobService : JobService() {

    private val executor = Executors.newSingleThreadExecutor()
    @Volatile
    private var currentJobStopped: AtomicBoolean? = null
    @Volatile
    private var activeTitle: String = "تحديث نظام المودم"
    @Volatile
    private var activePartPath: String = ""
    @Volatile
    private var activeExpectedSize: Long = 0L

    override fun onStartJob(params: JobParameters): Boolean {
        val extras = params.extras
        val releaseId = extras.getInt("releaseId", 0)
        val downloadUrl = extras.getString("downloadUrl", "")
        val targetPath = extras.getString("targetPath", "")
        val partPath = extras.getString("partPath", "")
        val expectedSize = extras.getLong("fileSize", 0L)
        val expectedSha256 = extras.getString("fileSha256", "")
        val title = extras.getString("title", "تحديث نظام المودم")

        if (downloadUrl.isBlank() || targetPath.isBlank() || partPath.isBlank()) {
            return false
        }

        activeTitle = title
        activePartPath = partPath
        activeExpectedSize = expectedSize
        val jobStopped = AtomicBoolean(false)
        currentJobStopped = jobStopped

        val existingBytes = File(partPath).let { if (it.exists()) it.length() else 0L }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val initialNotification = FirmwareDownloadHelper.buildProgressNotification(
                context = applicationContext,
                title = title,
                receivedBytes = existingBytes,
                totalBytes = expectedSize,
                speedBps = 0L
            )
            setNotification(
                params,
                FirmwareDownloadHelper.PROGRESS_NOTIF_ID,
                initialNotification,
                JOB_END_NOTIFICATION_POLICY_DETACH
            )
        }

        executor.execute {
            val success = FirmwareDownloadHelper.downloadResumable(
                context = applicationContext,
                releaseId = releaseId,
                downloadUrl = downloadUrl,
                targetPath = targetPath,
                partPath = partPath,
                expectedSize = expectedSize,
                expectedSha256 = expectedSha256,
                title = title,
                onNotificationUpdate = { notif ->
                    if (!jobStopped.get() &&
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
                    ) {
                        setNotification(
                            params,
                            FirmwareDownloadHelper.PROGRESS_NOTIF_ID,
                            notif,
                            JOB_END_NOTIFICATION_POLICY_DETACH
                        )
                    }
                }
            )
            if (!jobStopped.get()) {
                val cancelled = FirmwareDownloadHelper.isCancelled ||
                    FirmwareDownloadHelper.isCancelFlagSet(applicationContext)
                val shouldReschedule = !success && !cancelled
                jobFinished(params, shouldReschedule)
            }
        }

        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        currentJobStopped?.set(true)
        FirmwareDownloadHelper.isSystemStopped = true
        FirmwareDownloadHelper.abortActiveConnection()

        val cancelledByUser = FirmwareDownloadHelper.isCancelled ||
            FirmwareDownloadHelper.isCancelFlagSet(applicationContext)

        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (cancelledByUser) {
            FirmwareDownloadHelper.isCancelled = true
            nm.cancel(FirmwareDownloadHelper.PROGRESS_NOTIF_ID)
            FirmwareDownloadHelper.saveAndEmitStatus(
                applicationContext,
                params.extras.getInt("releaseId", 0),
                "cancelled",
                0.0,
                0L,
                activeExpectedSize,
                0L
            )
            return false
        }

        val currentBytes = if (activePartPath.isNotEmpty()) {
            File(activePartPath).let { if (it.exists()) it.length() else 0L }
        } else {
            0L
        }
        val pausedNotif = FirmwareDownloadHelper.buildPausedNotification(
            context = applicationContext,
            title = activeTitle,
            receivedBytes = currentBytes,
            totalBytes = activeExpectedSize
        )
        nm.notify(FirmwareDownloadHelper.PROGRESS_NOTIF_ID, pausedNotif)
        return true
    }

    override fun onDestroy() {
        currentJobStopped?.set(true)
        FirmwareDownloadHelper.abortActiveConnection()
        executor.shutdownNow()
        super.onDestroy()
    }
}
