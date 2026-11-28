package com.sam4g.app_settings

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.EventChannel
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

object FirmwareDownloadHelper {
    const val CHANNEL_ID = "modem_firmware_download_channel_v2"
    const val COMPLETED_CHANNEL_ID = "modem_firmware_completed_channel"
    const val CHANNEL_NAME = "تحديثات نظام المودم"
    const val PROGRESS_NOTIF_ID = 9101
    const val COMPLETED_NOTIF_ID = 9102
    const val JOB_ID = 9103
    const val ACTION_FIRMWARE_PROGRESS = "com.sam4g.app_settings.ACTION_FIRMWARE_PROGRESS"

    private const val PREFS_NAME = "ModemFirmwareDownloadPrefs"
    private const val STATUS_FILE_NAME = "fw_job_status.json"
    private const val CANCEL_FLAG_FILE_NAME = "fw_cancel.flag"

    private const val APP_PACKAGE = "com.sam4g.app_settings"
    private const val USER_AGENT = "Settings-App/1.0.4"
    private const val HMAC_SALT = "linkary_mobile_firmware_secure_salt_2026"

    @Volatile
    var isCancelled: Boolean = false

    @Volatile
    var isSystemStopped: Boolean = false

    @Volatile
    var eventSink: EventChannel.EventSink? = null

    @Volatile
    private var activeConnection: HttpURLConnection? = null

    private val random = SecureRandom()

    fun abortActiveConnection() {
        try {
            activeConnection?.disconnect()
        } catch (_: Exception) {}
    }

    fun markCancelRequested(context: Context) {
        isCancelled = true
        try {
            File(context.filesDir, CANCEL_FLAG_FILE_NAME).writeText(System.currentTimeMillis().toString())
        } catch (_: Exception) {}
    }

    fun clearCancelRequested(context: Context) {
        isCancelled = false
        try {
            val f = File(context.filesDir, CANCEL_FLAG_FILE_NAME)
            if (f.exists()) f.delete()
        } catch (_: Exception) {}
    }

    fun isCancelFlagSet(context: Context): Boolean {
        return try {
            File(context.filesDir, CANCEL_FLAG_FILE_NAME).exists()
        } catch (_: Exception) {
            false
        }
    }

    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val progressChannel = NotificationChannel(
                    CHANNEL_ID,
                    CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = "متابعة تنزيل ملف تحديث نظام المودم في الخلفية"
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                }
                manager.createNotificationChannel(progressChannel)
            }
            if (manager.getNotificationChannel(COMPLETED_CHANNEL_ID) == null) {
                val completedChannel = NotificationChannel(
                    COMPLETED_CHANNEL_ID,
                    "اكتمال تنزيل تحديث المودم",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "تنبيه عند اكتمال تنزيل تحديث المودم وجاهزيته للتثبيت"
                }
                manager.createNotificationChannel(completedChannel)
            }
        }
    }

    fun buildProgressNotification(
        context: Context,
        title: String,
        receivedBytes: Long,
        totalBytes: Long,
        speedBps: Long
    ): Notification {
        createChannel(context)
        val pct = if (totalBytes > 0) ((receivedBytes * 100L) / totalBytes).toInt().coerceIn(0, 100) else 0
        val receivedMb = String.format(Locale.US, "%.1f", receivedBytes / (1024.0 * 1024.0))
        val totalMb = if (totalBytes > 0) String.format(Locale.US, "%.1f", totalBytes / (1024.0 * 1024.0)) else "--"
        val speedKb = if (speedBps > 0) " • ${speedBps / 1024} KB/s" else ""

        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("open_screen", "firmware_update")
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            9101,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title.ifBlank { "جاري تنزيل تحديث المودم" })
            .setContentText("$receivedMb / $totalMb MB ($pct%)$speedKb")
            .setProgress(100, pct, totalBytes <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(pendingIntent)
            .build()
    }

    fun buildPausedNotification(
        context: Context,
        title: String,
        receivedBytes: Long,
        totalBytes: Long
    ): Notification {
        createChannel(context)
        val pct = if (totalBytes > 0) ((receivedBytes * 100L) / totalBytes).toInt().coerceIn(0, 100) else 0
        val receivedMb = String.format(Locale.US, "%.1f", receivedBytes / (1024.0 * 1024.0))
        val totalMb = if (totalBytes > 0) String.format(Locale.US, "%.1f", totalBytes / (1024.0 * 1024.0)) else "--"

        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("open_screen", "firmware_update")
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            9101,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title.ifBlank { "تنزيل تحديث المودم" })
            .setContentText("تم الإيقاف مؤقتاً ($receivedMb / $totalMb MB • $pct%) — سيُستأنف تلقائياً")
            .setProgress(100, pct, totalBytes <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(pendingIntent)
            .build()
    }

    fun showCompletedNotification(context: Context, title: String) {
        createChannel(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(PROGRESS_NOTIF_ID)

        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("open_screen", "firmware_update")
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            9102,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notif = NotificationCompat.Builder(context, COMPLETED_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("اكتمل تنزيل تحديث المودم")
            .setContentText("$title — اضغط هنا لبدء التثبيت بأمان")
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(pendingIntent)
            .build()

        manager.notify(COMPLETED_NOTIF_ID, notif)
    }

    fun saveAndEmitStatus(
        context: Context,
        releaseId: Int,
        status: String,
        progress: Double,
        receivedBytes: Long,
        totalBytes: Long,
        speedBps: Long,
        filePath: String? = null,
        error: String? = null
    ) {
        try {
            val json = JSONObject().apply {
                put("releaseId", releaseId)
                put("status", status)
                put("progress", progress)
                put("receivedBytes", receivedBytes)
                put("totalBytes", totalBytes)
                put("speedBytesPerSec", speedBps)
                put("filePath", filePath ?: "")
                put("error", error ?: "")
                put("updatedAtMs", System.currentTimeMillis())
            }
            val tmp = File(context.filesDir, "$STATUS_FILE_NAME.tmp")
            val dst = File(context.filesDir, STATUS_FILE_NAME)
            tmp.writeText(json.toString())
            if (!tmp.renameTo(dst)) {
                dst.writeText(json.toString())
            }
        } catch (_: Exception) {}

        // بث داخلي مقيّد بالتطبيق لربط عملية التنزيل :fw_transfer مع الواجهة الرئيسية فورياً
        try {
            val broadcast = Intent(ACTION_FIRMWARE_PROGRESS).apply {
                setPackage(context.packageName)
                putExtra("releaseId", releaseId)
                putExtra("status", status)
                putExtra("progress", progress)
                putExtra("receivedBytes", receivedBytes)
                putExtra("totalBytes", totalBytes)
                putExtra("speedBytesPerSec", speedBps)
                putExtra("filePath", filePath ?: "")
                putExtra("error", error ?: "")
            }
            context.sendBroadcast(broadcast)
        } catch (_: Exception) {}

        val payload = hashMapOf<String, Any?>(
            "releaseId" to releaseId,
            "status" to status,
            "progress" to progress,
            "receivedBytes" to receivedBytes,
            "totalBytes" to totalBytes,
            "speedBytesPerSec" to speedBps,
            "filePath" to filePath,
            "error" to error
        )
        android.os.Handler(android.os.Looper.getMainLooper()).post {
            try {
                eventSink?.success(payload)
            } catch (_: Exception) {}
        }
    }

    fun getStatusMap(context: Context): Map<String, Any?> {
        try {
            val file = File(context.filesDir, STATUS_FILE_NAME)
            if (file.exists()) {
                val json = JSONObject(file.readText())
                return mapOf(
                    "releaseId" to json.optInt("releaseId", 0),
                    "status" to json.optString("status", "idle"),
                    "progress" to json.optDouble("progress", 0.0),
                    "receivedBytes" to json.optLong("receivedBytes", 0L),
                    "totalBytes" to json.optLong("totalBytes", 0L),
                    "speedBytesPerSec" to json.optLong("speedBytesPerSec", 0L),
                    "filePath" to json.optString("filePath", ""),
                    "error" to json.optString("error", "")
                )
            }
        } catch (_: Exception) {}

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return mapOf(
            "releaseId" to prefs.getInt("release_id", 0),
            "status" to (prefs.getString("status", "idle") ?: "idle"),
            "progress" to prefs.getFloat("progress", 0f).toDouble(),
            "receivedBytes" to prefs.getLong("received_bytes", 0L),
            "totalBytes" to prefs.getLong("total_bytes", 0L),
            "speedBytesPerSec" to prefs.getLong("speed_bps", 0L),
            "filePath" to (prefs.getString("file_path", "") ?: ""),
            "error" to (prefs.getString("error", "") ?: "")
        )
    }

    /**
     * تنزيل ملف .bin مع استكمال HTTP Range 206 وإعادة المحاولة التلقائية وفحص SHA-256
     */
    fun downloadResumable(
        context: Context,
        releaseId: Int,
        downloadUrl: String,
        targetPath: String,
        partPath: String,
        expectedSize: Long,
        expectedSha256: String,
        title: String,
        onNotificationUpdate: ((Notification) -> Unit)? = null
    ): Boolean {
        isCancelled = isCancelFlagSet(context)
        if (isCancelled) return false
        isSystemStopped = false
        val targetFile = File(targetPath)
        val partFile = File(partPath)
        targetFile.parentFile?.mkdirs()

        // 1. التحقق أولاً إذا كان الملف مكتمل وموثّق مسبقاً (تنزيل لمرة واحدة فقط)
        if (verifyExistingFile(targetFile, expectedSize, expectedSha256)) {
            val size = targetFile.length()
            saveAndEmitStatus(context, releaseId, "completed", 1.0, size, size, 0L, targetPath, null)
            showCompletedNotification(context, title)
            return true
        }

        // 2. إذا كان ملف .part قد اكتمل مسبقاً، نفحصه وننقله فوراً دون اتصال بالإنترنت
        if (expectedSize > 0 && partFile.exists() && partFile.length() == expectedSize) {
            if (verifySha256(partFile, expectedSha256)) {
                if (targetFile.exists()) targetFile.delete()
                partFile.renameTo(targetFile)
                saveAndEmitStatus(context, releaseId, "completed", 1.0, expectedSize, expectedSize, 0L, targetPath, null)
                showCompletedNotification(context, title)
                return true
            } else {
                partFile.delete()
            }
        }

        val maxAttempts = 6
        var attempt = 0
        var lastError = "تعذر تنزيل ملف التحديث."
        var serverTimeOffsetMillis = 0L

        while (attempt < maxAttempts && !isCancelled && !isCancelFlagSet(context) && !isSystemStopped) {
            attempt++
            var existingBytes = if (partFile.exists()) partFile.length() else 0L
            if (expectedSize > 0 && existingBytes > expectedSize) {
                partFile.delete()
                existingBytes = 0L
            }

            var conn: HttpURLConnection? = null
            try {
                val url = URL(downloadUrl)
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 20_000
                    readTimeout = 30_000
                    instanceFollowRedirects = true
                    applySignedHeaders(this, url.path, System.currentTimeMillis() + serverTimeOffsetMillis)
                    if (existingBytes > 0) {
                        setRequestProperty("Range", "bytes=$existingBytes-")
                    }
                }
                activeConnection = conn

                var code = conn.responseCode

                // معالجة فرق التوقيت أو التحقق من مصادقة Nginx Basic عند 401
                if (code == 401) {
                    val wwwAuth = conn.getHeaderField("WWW-Authenticate") ?: ""
                    if (wwwAuth.contains("Basic", ignoreCase = true)) {
                        lastError = "مسار تنزيل التحديث محمي بمصادقة الخادم (Nginx Basic Auth)."
                        conn.disconnect()
                        break
                    }
                    val serverDateMs = parseHttpDate(conn.getHeaderField("Date"))
                    conn.disconnect()
                    if (serverDateMs != null) {
                        serverTimeOffsetMillis = serverDateMs - System.currentTimeMillis()
                        conn = (url.openConnection() as HttpURLConnection).apply {
                            requestMethod = "GET"
                            connectTimeout = 20_000
                            readTimeout = 30_000
                            instanceFollowRedirects = true
                            applySignedHeaders(this, url.path, serverDateMs)
                            if (existingBytes > 0) {
                                setRequestProperty("Range", "bytes=$existingBytes-")
                            }
                        }
                        activeConnection = conn
                        code = conn.responseCode
                    }
                }

                if (code == 416) {
                    conn.disconnect()
                    partFile.delete()
                    continue
                }

                if (code == 429) {
                    lastError = "تم تجاوز حد تنزيل التحديثات المسموح، يرجى المحاولة لاحقاً."
                    conn.disconnect()
                    break
                }

                if (code == 401) {
                    lastError = "فشل التحقق الأمني أثناء طلب ملف التحديث."
                    conn.disconnect()
                    break
                }

                if (code != 200 && code != 206) {
                    lastError = "تعذر تنزيل ملف التحديث من الخادم ($code)."
                    conn.disconnect()
                    Thread.sleep((attempt * 2000L).coerceAtMost(8000L))
                    continue
                }

                val isPartial = (code == 206)
                val appendMode = isPartial && existingBytes > 0
                val startOffset = if (appendMode) existingBytes else 0L
                val contentLen = conn.contentLengthLong
                val totalBytes = when {
                    expectedSize > 0 -> expectedSize
                    contentLen > 0 -> startOffset + contentLen
                    else -> 0L
                }

                var received = startOffset
                val buffer = ByteArray(16 * 1024)
                var windowBytes = 0L
                var windowStartNs = System.nanoTime()
                var lastEmitMs = 0L

                FileOutputStream(partFile, appendMode).use { fos ->
                    conn.inputStream.use { input ->
                        while (!isCancelled && !isCancelFlagSet(context) && !isSystemStopped) {
                            val read = input.read(buffer)
                            if (read == -1) break
                            fos.write(buffer, 0, read)
                            received += read
                            windowBytes += read

                            val nowMs = System.currentTimeMillis()
                            if (nowMs - lastEmitMs >= 500L) {
                                val elapsedSec = (System.nanoTime() - windowStartNs) / 1_000_000_000.0
                                val speedBps = if (elapsedSec > 0.1) (windowBytes / elapsedSec).toLong() else 0L
                                val prog = if (totalBytes > 0) (received.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 1.0) else 0.0

                                saveAndEmitStatus(
                                    context, releaseId, "downloading", prog, received, totalBytes, speedBps
                                )
                                val notif = buildProgressNotification(context, title, received, totalBytes, speedBps)
                                if (onNotificationUpdate != null) {
                                    onNotificationUpdate(notif)
                                } else {
                                    val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                                    nm.notify(PROGRESS_NOTIF_ID, notif)
                                }

                                lastEmitMs = nowMs
                                if (elapsedSec >= 2.0) {
                                    windowBytes = 0L
                                    windowStartNs = System.nanoTime()
                                }
                            }
                        }
                    }
                    fos.flush()
                }

                if (isCancelled || isCancelFlagSet(context)) {
                    saveAndEmitStatus(context, releaseId, "cancelled", 0.0, received, totalBytes, 0L)
                    val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.cancel(PROGRESS_NOTIF_ID)
                    return false
                }
                if (isSystemStopped) {
                    return false
                }

                // التحقق من الحجم الكامل والـ SHA-256
                val finalTotal = if (expectedSize > 0) expectedSize else received
                if (expectedSize > 0 && partFile.length() != expectedSize) {
                    lastError = "انقطع الاتصال قبل اكتمال الملف، جاري استئناف التنزيل..."
                    Thread.sleep(2000L)
                    continue
                }

                saveAndEmitStatus(context, releaseId, "verifying", 1.0, received, finalTotal, 0L)
                if (!verifySha256(partFile, expectedSha256)) {
                    partFile.delete()
                    lastError = "فشل التحقق من سلامة الملف (SHA-256)."
                    Thread.sleep(2000L)
                    continue
                }

                if (targetFile.exists()) targetFile.delete()
                if (!partFile.renameTo(targetFile)) {
                    partFile.copyTo(targetFile, overwrite = true)
                    partFile.delete()
                }

                saveAndEmitStatus(context, releaseId, "completed", 1.0, finalTotal, finalTotal, 0L, targetPath, null)
                showCompletedNotification(context, title)
                return true
            } catch (e: Exception) {
                if (isSystemStopped || isCancelled || isCancelFlagSet(context)) {
                    break
                }
                lastError = "انقطع الاتصال أثناء التنزيل (${e.message ?: "خطأ شبكة"})."
                try {
                    Thread.sleep((attempt * 2000L).coerceAtMost(8000L))
                } catch (_: InterruptedException) {}
            } finally {
                activeConnection = null
                try {
                    conn?.disconnect()
                } catch (_: Exception) {}
            }
        }

        if (isCancelled || isCancelFlagSet(context)) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(PROGRESS_NOTIF_ID)
            saveAndEmitStatus(context, releaseId, "cancelled", 0.0, 0L, expectedSize, 0L)
            return false
        }

        if (!isSystemStopped) {
            val currentBytes = if (partFile.exists()) partFile.length() else 0L
            val prog = if (expectedSize > 0) (currentBytes.toDouble() / expectedSize.toDouble()).coerceIn(0.0, 1.0) else 0.0
            saveAndEmitStatus(context, releaseId, "failed", prog, currentBytes, expectedSize, 0L, null, lastError)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(PROGRESS_NOTIF_ID)
        }
        return false
    }

    private fun applySignedHeaders(conn: HttpURLConnection, uriPath: String, nowMillis: Long) {
        val ts = nowMillis / 1000L
        val suffix = String.format(Locale.US, "%06d", random.nextInt(1_000_000))
        val nonce = "${System.nanoTime()}_$suffix"
        val payload = "$ts:$nonce:$uriPath"
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(HMAC_SALT.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        val sig = mac.doFinal(payload.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

        conn.setRequestProperty("User-Agent", USER_AGENT)
        conn.setRequestProperty("X-Timestamp", ts.toString())
        conn.setRequestProperty("X-Request-Nonce", nonce)
        conn.setRequestProperty("X-App-Signature", sig)
        conn.setRequestProperty("X-App-Package", APP_PACKAGE)
        conn.setRequestProperty("Accept", "application/octet-stream")
    }

    private fun parseHttpDate(raw: String?): Long? {
        if (raw.isNullOrBlank()) return null
        val patterns = listOf(
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        )
        for (pattern in patterns) {
            try {
                val fmt = SimpleDateFormat(pattern, Locale.US).apply {
                    timeZone = TimeZone.getTimeZone("GMT")
                }
                return fmt.parse(raw.trim())?.time
            } catch (_: Exception) {}
        }
        return null
    }

    fun verifyExistingFile(file: File, expectedSize: Long, expectedSha256: String): Boolean {
        if (!file.exists() || !file.isFile || file.length() <= 0L) return false
        if (expectedSize > 0 && file.length() != expectedSize) return false
        return verifySha256(file, expectedSha256)
    }

    fun verifySha256(file: File, expectedSha256: String): Boolean {
        val cleanExpected = expectedSha256.trim().lowercase(Locale.US)
        if (cleanExpected.isEmpty()) return true
        if (!file.exists()) return false
        val digest = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(16 * 1024)
        FileInputStream(file).use { fis ->
            while (true) {
                val r = fis.read(buf)
                if (r == -1) break
                digest.update(buf, 0, r)
            }
        }
        val actual = digest.digest().joinToString("") { "%02x".format(it) }
        return actual == cleanExpected
    }
}
