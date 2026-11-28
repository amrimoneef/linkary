package com.sam4g.app_settings

import android.os.Handler
import android.os.Looper
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import java.io.ByteArrayOutputStream
import android.app.AppOpsManager
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import java.net.NetworkInterface
import android.net.VpnService
import androidx.core.content.ContextCompat
import android.os.Build
import android.os.Process
import android.system.OsConstants
import android.provider.Settings
import android.util.LruCache
import android.util.Log
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.media.AudioAttributes
import android.net.wifi.WifiManager
import android.net.wifi.WifiInfo
import android.os.Bundle
import androidx.activity.enableEdgeToEdge
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.os.PersistableBundle
import android.os.PowerManager
import android.view.WindowManager
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat

class MainActivity: FlutterFragmentActivity() {
    private val CHANNEL = "com.linkary.mifi/usage"
    private val FIREWALL_CHANNEL = "com.linkary.mifi/firewall"
    private val MONITOR_CHANNEL = "com.linkary.mifi/monitor"
    private val WIFI_RSSI_CHANNEL = "com.linkary/wifi_rssi"
    private val ANTI_LOSS_CHANNEL = "com.linkary/anti_loss"
    private val QUICK_SETTINGS_TILE_CHANNEL = "com.linkary/quick_settings_tile"
    private val FIRMWARE_CHANNEL = "com.linkary/firmware_download"
    private val FIRMWARE_EVENT_CHANNEL = "com.linkary/firmware_download_events"
    private val VPN_REQUEST_CODE = 1001
    private var vpnPendingResult: MethodChannel.Result? = null
    private var firmwareWakeLock: PowerManager.WakeLock? = null
    private var firmwareWifiLock: WifiManager.WifiLock? = null
    
    // 🚀 Icon Cache to prevent expensive extractions on every refresh
    private val iconCache = LruCache<String, ByteArray>(1000) // Cache for 1000 icons (approx 5MB of RAM)

    private var pendingAction: String? = null
    private var firmwareProgressReceiver: BroadcastReceiver? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        handleIntentAction(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntentAction(intent)
    }

    private fun handleIntentAction(intent: Intent?) {
        val action = intent?.getStringExtra("action") ?: intent?.getStringExtra("open_screen")
        if (action != null) {
            pendingAction = action
            try {
                flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                    MethodChannel(messenger, "com.linkary/quick_notification")
                        .invokeMethod("onActionReceived", action)
                }
            } catch (_: Exception) {}
        }
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "checkUsagePermission" -> {
                    result.success(hasUsagePermission())
                }
                "requestUsagePermission" -> {
                    try {
                        val intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
                        startActivity(intent)
                    } catch (e: Exception) {
                        // Fallback in case the action is not supported
                    }
                    result.success(null)
                }
                "getAppUsage" -> {
                    val startTime = (call.argument<Number>("startTime")?.toLong()) ?: 0L
                    val endTime = (call.argument<Number>("endTime")?.toLong()) ?: System.currentTimeMillis()
                    
                    if (hasUsagePermission()) {
                        Thread {
                            try {
                                val usageData = getWifiUsageStats(startTime, endTime)
                                Handler(Looper.getMainLooper()).post {
                                    result.success(usageData)
                                }
                            } catch (e: Exception) {
                                Handler(Looper.getMainLooper()).post {
                                    result.error("ERROR", e.message, null)
                                }
                            }
                        }.start()
                    } else {
                        result.error("PERMISSION_DENIED", "Usage access not granted", null)
                    }
                }
                "clearIconCache" -> {
                    iconCache.evictAll()
                    result.success(true)
                }
                "getInstalledApps" -> {
                    Thread {
                        try {
                            val apps = getInstalledApps()
                            Handler(Looper.getMainLooper()).post {
                                result.success(apps)
                            }
                        } catch (e: Exception) {
                            Handler(Looper.getMainLooper()).post {
                                result.error("ERROR", e.message, null)
                            }
                        }
                    }.start()
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FIREWALL_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "prepareVpn" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        // Request notification permission silently if needed
                        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1002)
                        }
                    }
                    val intent = VpnService.prepare(this)
                    if (intent != null) {
                        vpnPendingResult = result
                        startActivityForResult(intent, VPN_REQUEST_CODE)
                    } else {
                        result.success(true)
                    }
                }
                "startFirewall" -> {
                    val apps = call.argument<List<String>>("apps") ?: emptyList()
                    val i = Intent(this, LinkaryFirewallService::class.java)
                        .setAction("START")
                        .putStringArrayListExtra("apps", ArrayList(apps))
                    startForegroundServiceCompat(i)
                    result.success(true)
                }
                "updateFirewall" -> {
                    val apps = call.argument<List<String>>("apps") ?: emptyList()
                    val i = Intent(this, LinkaryFirewallService::class.java)
                        .setAction("UPDATE")
                        .putStringArrayListExtra("apps", ArrayList(apps))
                    startForegroundServiceCompat(i)
                    result.success(true)
                }
                "stopFirewall" -> {
                    val i = Intent(this, LinkaryFirewallService::class.java).setAction("STOP")
                    startForegroundServiceCompat(i)
                    result.success(true)
                }
                "isFirewallActive" -> {
                    result.success(LinkaryFirewallService.isRunning)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MONITOR_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startMonitor" -> {
                    // تشغيل خدمة VPN في وضع المراقبة فقط (بدون tunnel)
                    val i = Intent(this, LinkaryFirewallService::class.java).setAction("MONITOR")
                    startForegroundServiceCompat(i)
                    result.success(true)
                }
                "stopMonitor" -> {
                    // إيقاف الخدمة بالكامل (فقط إذا لم يكن VPN نشطاً)
                    if (!LinkaryFirewallService.isVpnActive) {
                        val i = Intent(this, LinkaryFirewallService::class.java).setAction("STOP")
                        startForegroundServiceCompat(i)
                    }
                    result.success(true)
                }
                "isMonitorRunning" -> {
                    result.success(LinkaryFirewallService.isMonitoring)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ANTI_LOSS_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startAntiLoss" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1003)
                        }
                    }
                    val soundName = call.argument<String>("soundName") ?: "alarm1"
                    // Read current BSSID: prefer Flutter-provided, fallback to reading it here
                    var bssid = call.argument<String>("bssid") ?: ""
                    if (bssid.isEmpty()) {
                        try {
                            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                            bssid = wm.connectionInfo.bssid ?: ""
                        } catch (_: Exception) {}
                    }
                    val i = Intent(this, AntiLossService::class.java).apply {
                        action = "START"
                        putExtra("soundName", soundName)
                        putExtra("bssid", bssid)
                    }
                    startForegroundServiceCompat(i)
                    result.success(true)
                }
                "previewAlarmSound" -> {
                    val soundName = call.argument<String>("soundName") ?: "alarm1"
                    previewSound(soundName)
                    result.success(true)
                }
                "stopAntiLoss" -> {
                    val i = Intent(this, AntiLossService::class.java).setAction("STOP")
                    startForegroundServiceCompat(i)
                    result.success(true)
                }
                "isAntiLossRunning" -> {
                    result.success(AntiLossService.isRunning)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIFI_RSSI_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getWifiInfo" -> {
                    try {
                        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                        val wifiInfo = wifiManager.connectionInfo
                        val ssid = wifiInfo.ssid?.replace("\"", "") ?: ""
                        result.success(mapOf(
                            "rssi" to wifiInfo.rssi,
                            "frequency" to wifiInfo.frequency,
                            "ssid" to ssid
                        ))
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "getRssi" -> {
                    try {
                        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                        val wifiInfo = wifiManager.connectionInfo
                        result.success(wifiInfo.rssi)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "getFrequency" -> {
                    try {
                        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                        val wifiInfo = wifiManager.connectionInfo
                        result.success(wifiInfo.frequency)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "getSSID" -> {
                    try {
                        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                        val wifiInfo = wifiManager.connectionInfo
                        val ssid = wifiInfo.ssid?.replace("\"", "") ?: ""
                        result.success(ssid)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "getBSSID" -> {
                    try {
                        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                        val wifiInfo = wifiManager.connectionInfo
                        result.success(wifiInfo.bssid ?: "")
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, QUICK_SETTINGS_TILE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestAddTile" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        try {
                            val statusBarManager = getSystemService(android.app.StatusBarManager::class.java)
                            val component = ComponentName(this, LinkaryTileService::class.java)
                            val icon = android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_qs_modem)
                            statusBarManager.requestAddTileService(
                                component,
                                "رصيد SAM4G",
                                icon,
                                { runnable -> Handler(Looper.getMainLooper()).post(runnable) },
                                { resultCode ->
                                    Log.d("LinkaryTile", "Add tile result: $resultCode")
                                    result.success(resultCode == android.app.StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED)
                                }
                            )
                        } catch (e: Exception) {
                            Log.w("LinkaryTile", "Error requesting tile add: ${e.message}")
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "isTileAddSupported" -> {
                    result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
                }
                "updateTile" -> {
                    LinkaryTileService.requestUpdate(this)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.linkary/quick_notification").setMethodCallHandler { call, result ->
            when (call.method) {
                "showCustomNotification" -> {
                    try {
                        val isConnected   = call.argument<Boolean>("is_connected") ?: false
                        val balanceText   = call.argument<String>("balance_text") ?: "-- GB"
                        val daysRemaining = call.argument<String>("days_remaining") ?: "-- يوم"
                        val batteryLevel  = call.argument<Int>("battery_level") ?: 0
                        val isCharging    = call.argument<Boolean>("is_charging") ?: false
                        val signalBars    = call.argument<Int>("signal_bars") ?: 0
                        val devicesCount  = call.argument<Int>("devices_count") ?: 0
                        val lastUpdated   = call.argument<String>("last_updated_time") ?: "00:00"
                        val quotaProgress = call.argument<Int>("quota_progress") ?: 50
                        val totalPlan     = call.argument<String>("total_plan") ?: "باقة نشطة"
                        val sessionId     = call.argument<String>("session_id")

                        // 💾 حفظ session_id في SharedPreferences حتى يتمكن WidgetActionReceiver من استخدامها
                        if (!sessionId.isNullOrBlank()) {
                            getSharedPreferences(NotificationHelper.PREFS_NAME, Context.MODE_PRIVATE)
                                .edit()
                                .putString(WidgetActionReceiver.SESSION_ID_KEY, sessionId)
                                .apply()
                        }

                        // 💾 حفظ آخر حالة للإشعار لإعادة إنشائه بعد إعادة تشغيل الجهاز
                        NotificationHelper.saveNotifState(
                            context       = applicationContext,
                            isConnected   = isConnected,
                            balanceText   = balanceText,
                            daysRemaining = daysRemaining,
                            batteryLevel  = batteryLevel,
                            isCharging    = isCharging,
                            signalBars    = signalBars,
                            devicesCount  = devicesCount,
                            lastUpdated   = lastUpdated,
                            quotaProgress = quotaProgress,
                            totalPlan     = totalPlan
                        )

                        // 🔔 عرض الإشعار عبر NotificationHelper (مع DecoratedCustomViewStyle وأزرار وظيفية)
                        NotificationHelper.showNotification(
                            context       = applicationContext,
                            isConnected   = isConnected,
                            balanceText   = balanceText,
                            daysRemaining = daysRemaining,
                            batteryLevel  = batteryLevel,
                            isCharging    = isCharging,
                            signalBars    = signalBars,
                            devicesCount  = devicesCount,
                            lastUpdated   = lastUpdated,
                            quotaProgress = quotaProgress,
                            totalPlan     = totalPlan
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "cancelCustomNotification" -> {
                    try {
                        NotificationHelper.cancelNotification(applicationContext)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "getPendingAction" -> {
                    val act = pendingAction
                    pendingAction = null
                    result.success(act)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, FIRMWARE_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    FirmwareDownloadHelper.eventSink = events
                    registerFirmwareProgressReceiver()
                }

                override fun onCancel(arguments: Any?) {
                    FirmwareDownloadHelper.eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FIRMWARE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startUidtDownload" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        FirmwareDownloadHelper.clearCancelRequested(applicationContext)
                        val releaseId = call.argument<Int>("releaseId") ?: 0
                        val downloadUrl = call.argument<String>("downloadUrl") ?: ""
                        val targetPath = call.argument<String>("targetPath") ?: ""
                        val partPath = call.argument<String>("partPath") ?: ""
                        val fileSize = call.argument<Number>("fileSize")?.toLong() ?: 0L
                        val fileSha256 = call.argument<String>("fileSha256") ?: ""
                        val title = call.argument<String>("title") ?: "تحديث نظام المودم"

                        val extras = PersistableBundle().apply {
                            putInt("releaseId", releaseId)
                            putString("downloadUrl", downloadUrl)
                            putString("targetPath", targetPath)
                            putString("partPath", partPath)
                            putLong("fileSize", fileSize)
                            putString("fileSha256", fileSha256)
                            putString("title", title)
                        }

                        val networkRequest = NetworkRequest.Builder()
                            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                            .build()

                        val jobInfoBuilder = JobInfo.Builder(
                            FirmwareDownloadHelper.JOB_ID,
                            ComponentName(this, FirmwareDownloadJobService::class.java)
                        )
                            .setUserInitiated(true)
                            .setRequiredNetwork(networkRequest)
                            .setExtras(extras)

                        if (fileSize > 0) {
                            jobInfoBuilder.setEstimatedNetworkBytes(fileSize, 0L)
                        }

                        val scheduler = getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
                        val scheduled = scheduler.schedule(jobInfoBuilder.build())
                        result.success(scheduled == JobScheduler.RESULT_SUCCESS)
                    } catch (e: Exception) {
                        Log.w("FirmwareDownload", "UIDT schedule fallback: ${e.message}")
                        result.success(false)
                    }
                }
                "cancelDownload" -> {
                    FirmwareDownloadHelper.markCancelRequested(applicationContext)
                    try {
                        val scheduler = getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
                        scheduler.cancel(FirmwareDownloadHelper.JOB_ID)
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        nm.cancel(FirmwareDownloadHelper.PROGRESS_NOTIF_ID)
                        FirmwareDownloadHelper.saveAndEmitStatus(
                            applicationContext, 0, "cancelled", 0.0, 0L, 0L, 0L
                        )
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "getDownloadStatus" -> {
                    val statusMap = FirmwareDownloadHelper.getStatusMap(applicationContext).toMutableMap()
                    val isJobScheduled = try {
                        val scheduler = getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
                        scheduler.getPendingJob(FirmwareDownloadHelper.JOB_ID) != null
                    } catch (_: Exception) {
                        false
                    }
                    statusMap["isJobActive"] = isJobScheduled
                    result.success(statusMap)
                }
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(true)
                }
                "acquireTransferLocks" -> {
                    acquireTransferLocks()
                    result.success(true)
                }
                "releaseTransferLocks" -> {
                    releaseTransferLocks()
                    result.success(true)
                }
                "bindProcessToModemWifi" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    result.success(bindProcessToModemWifi(enabled))
                }
                "getModemWifiDiagnostics" -> {
                    result.success(getModemWifiDiagnostics())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun acquireTransferLocks() {
        try {
            if (firmwareWakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                firmwareWakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "linkary:firmware_transfer")
                firmwareWakeLock?.setReferenceCounted(false)
            }
            if (firmwareWakeLock?.isHeld == false) {
                firmwareWakeLock?.acquire(15 * 60 * 1000L)
            }

            if (firmwareWifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                firmwareWifiLock = wm.createWifiLock(mode, "linkary:firmware_wifi")
                firmwareWifiLock?.setReferenceCounted(false)
            }
            if (firmwareWifiLock?.isHeld == false) {
                firmwareWifiLock?.acquire()
            }
        } catch (e: Exception) {
            Log.w("FirmwareDownload", "Lock acquire warning: ${e.message}")
        }
    }

    private fun releaseTransferLocks() {
        try {
            if (firmwareWakeLock?.isHeld == true) firmwareWakeLock?.release()
        } catch (_: Exception) {}
        try {
            if (firmwareWifiLock?.isHeld == true) firmwareWifiLock?.release()
        } catch (_: Exception) {}
    }

    private fun bindProcessToModemWifi(enabled: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            if (!enabled) {
                cm.bindProcessToNetwork(null)
            } else {
                val wifiNetwork = findModemWifiNetwork(cm)
                if (wifiNetwork != null) {
                    cm.bindProcessToNetwork(wifiNetwork)
                } else {
                    false
                }
            }
        } catch (e: Exception) {
            Log.w("FirmwareDownload", "bindProcessToModemWifi($enabled) warning: ${e.message}")
            false
        }
    }

    private fun findModemWifiNetwork(cm: ConnectivityManager): Network? {
        var fallbackWifi: Network? = null
        @Suppress("DEPRECATION")
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) continue
            fallbackWifi = network
            val lp = cm.getLinkProperties(network)
            val isModemSubnet = lp?.linkAddresses?.any {
                val host = it.address?.hostAddress ?: ""
                host.startsWith("192.168.8.")
            } == true || lp?.routes?.any {
                it.gateway?.hostAddress == "192.168.8.1"
            } == true
            if (isModemSubnet) return network
        }
        return fallbackWifi
    }

    private fun getModemWifiDiagnostics(): Map<String, Any> {
        var isHotspotEnabled = false
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces != null && interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                val name = iface.name?.lowercase() ?: continue
                if (iface.isUp && (name.startsWith("swlan") || name.startsWith("softap") || name.startsWith("ap"))) {
                    isHotspotEnabled = true
                    break
                }
            }
        } catch (_: Exception) {}

        var txLinkSpeedMbps = -1
        var rxLinkSpeedMbps = -1
        var rssi = -127
        var frequencyMhz = -1
        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            val info = wm.connectionInfo
            if (info != null) {
                rssi = info.rssi
                frequencyMhz = info.frequency
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    txLinkSpeedMbps = info.txLinkSpeedMbps
                    rxLinkSpeedMbps = info.rxLinkSpeedMbps
                } else {
                    @Suppress("DEPRECATION")
                    txLinkSpeedMbps = info.linkSpeed
                    rxLinkSpeedMbps = txLinkSpeedMbps
                }
            }
        } catch (_: Exception) {}

        return mapOf(
            "isHotspotEnabled" to isHotspotEnabled,
            "txLinkSpeedMbps" to txLinkSpeedMbps,
            "rxLinkSpeedMbps" to rxLinkSpeedMbps,
            "rssi" to rssi,
            "frequencyMhz" to frequencyMhz,
            "solSocket" to OsConstants.SOL_SOCKET,
            "soSndbuf" to OsConstants.SO_SNDBUF
        )
    }

    private fun registerFirmwareProgressReceiver() {
        if (firmwareProgressReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != FirmwareDownloadHelper.ACTION_FIRMWARE_PROGRESS) return
                val payload = hashMapOf<String, Any?>(
                    "releaseId" to intent.getIntExtra("releaseId", 0),
                    "status" to (intent.getStringExtra("status") ?: "idle"),
                    "progress" to intent.getDoubleExtra("progress", 0.0),
                    "receivedBytes" to intent.getLongExtra("receivedBytes", 0L),
                    "totalBytes" to intent.getLongExtra("totalBytes", 0L),
                    "speedBytesPerSec" to intent.getLongExtra("speedBytesPerSec", 0L),
                    "filePath" to intent.getStringExtra("filePath"),
                    "error" to intent.getStringExtra("error")
                )
                runOnUiThread {
                    try {
                        FirmwareDownloadHelper.eventSink?.success(payload)
                    } catch (_: Exception) {}
                }
            }
        }
        firmwareProgressReceiver = receiver
        ContextCompat.registerReceiver(
            this,
            receiver,
            IntentFilter(FirmwareDownloadHelper.ACTION_FIRMWARE_PROGRESS),
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
    }

    override fun onDestroy() {
        firmwareProgressReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {}
        }
        firmwareProgressReceiver = null
        releaseTransferLocks()
        bindProcessToModemWifi(false)
        super.onDestroy()
    }

    // تم نقل createQuickNotificationChannel إلى NotificationHelper.createChannel()

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_REQUEST_CODE) {
            if (resultCode == RESULT_OK) {
                vpnPendingResult?.success(true)
            } else {
                vpnPendingResult?.success(false)
            }
            vpnPendingResult = null
        }
    }

    private fun hasUsagePermission(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        } else {
            appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun startForegroundServiceCompat(intent: Intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun getWifiUsageStats(startTime: Long, endTime: Long): List<Map<String, Any?>> {
        val networkStatsManager = getSystemService(Context.NETWORK_STATS_SERVICE) as NetworkStatsManager
        val packageManager = packageManager
        val appUsageList = mutableListOf<Map<String, Any?>>()
        val usageStatsMap = getUsageStatsMap(startTime, endTime)

        try {
            val networkStats = networkStatsManager.querySummary(NetworkCapabilities.TRANSPORT_WIFI, null, startTime, endTime)
            val bucket = NetworkStats.Bucket()

            val uidRxMap = mutableMapOf<Int, Long>()
            val uidTxMap = mutableMapOf<Int, Long>()

            while (networkStats.hasNextBucket()) {
                networkStats.getNextBucket(bucket)
                val uid = bucket.uid

                uidRxMap[uid] = uidRxMap.getOrDefault(uid, 0L) + bucket.rxBytes
                uidTxMap[uid] = uidTxMap.getOrDefault(uid, 0L) + bucket.txBytes
            }
            networkStats.close()

            val packages = packageManager.getInstalledApplications(PackageManager.GET_META_DATA)
            for (appInfo in packages) {
                val uid = appInfo.uid
                val rxBytes = uidRxMap[uid] ?: 0L
                val txBytes = uidTxMap[uid] ?: 0L
                val totalBytes = rxBytes + txBytes

                if (totalBytes > 1024) {
                    val appName = packageManager.getApplicationLabel(appInfo).toString()
                    val packageName = appInfo.packageName
                    val stats = usageStatsMap[packageName]
                    


                    val map = mapOf(
                        "packageName" to packageName,
                        "appName" to appName,
                        "totalBytes" to totalBytes,
                        "rxBytes" to rxBytes,
                        "txBytes" to txBytes,
                        "lastActiveTime" to (stats?.get("lastTimeUsed") ?: 0L),
                        "usageTime" to (stats?.get("totalTimeInForeground") ?: 0L),
                        "iconData" to getIconByteArray(packageName)
                    )
                    appUsageList.add(map)
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        return appUsageList
    }

    private fun getInstalledApps(): List<Map<String, Any?>> {
        val packageManager = packageManager
        val appsList = mutableListOf<Map<String, Any?>>()
        val packages = packageManager.getInstalledApplications(PackageManager.GET_META_DATA)
        val usageStatsMap = getUsageStatsMap(System.currentTimeMillis() - 86400000L, System.currentTimeMillis()) // Today's stats

        for (appInfo in packages) {
            val appName = packageManager.getApplicationLabel(appInfo).toString()
            val packageName = appInfo.packageName
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            val stats = usageStatsMap[packageName]
            


            val map = mapOf(
                "packageName" to packageName,
                "appName" to appName,
                "isSystemApp" to isSystem,
                "lastActiveTime" to (stats?.get("lastTimeUsed") ?: 0L),
                "usageTime" to (stats?.get("totalTimeInForeground") ?: 0L),
                "iconData" to getIconByteArray(packageName)
            )
            appsList.add(map)
        }
        return appsList
    }

    private fun getUsageStatsMap(startTime: Long, endTime: Long): Map<String, Map<String, Long>> {
        val usageStatsManager = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val stats = usageStatsManager.queryAndAggregateUsageStats(startTime, endTime)
        return stats.mapValues { (_, usageStats) ->
            mapOf(
                "lastTimeUsed" to usageStats.lastTimeUsed,
                "totalTimeInForeground" to usageStats.totalTimeInForeground
            )
        }
    }

    private fun getIconByteArray(packageName: String): ByteArray? {
        // 1. Check Cache first
        val cached = iconCache.get(packageName)
        if (cached != null) return cached

        try {
            val drawable = packageManager.getApplicationIcon(packageName)
            val bitmap = if (drawable is BitmapDrawable) {
                drawable.bitmap
            } else {
                val bmp = Bitmap.createBitmap(
                    drawable.intrinsicWidth.coerceAtLeast(1),
                    drawable.intrinsicHeight.coerceAtLeast(1),
                    Bitmap.Config.ARGB_8888
                )
                val canvas = Canvas(bmp)
                drawable.setBounds(0, 0, canvas.width, canvas.height)
                drawable.draw(canvas)
                bmp
            }

            // 🚀 Downscale to 64x64 (even smaller than before) for extreme efficiency
            val scaledBmp = Bitmap.createScaledBitmap(bitmap, 64, 64, true)

            val stream = ByteArrayOutputStream()
            scaledBmp.compress(Bitmap.CompressFormat.PNG, 80, stream) // 80% quality is enough for tiny icons
            val byteArray = stream.toByteArray()
            
            // 2. Save to Cache
            iconCache.put(packageName, byteArray)
            
            return byteArray
        } catch (e: Exception) {
            return null
        }
    }

    private var previewPlayer: MediaPlayer? = null

    private fun previewSound(soundName: String) {
        previewPlayer?.stop()
        previewPlayer?.release()
        previewPlayer = null

        val soundResId = when (soundName) {
            "alarm1" -> resources.getIdentifier("alarm1", "raw", packageName)
            "alarm2" -> resources.getIdentifier("alarm2", "raw", packageName)
            "alarm3" -> resources.getIdentifier("alarm3", "raw", packageName)
            else -> 0
        }

        try {
            previewPlayer = MediaPlayer().apply {
                if (soundResId != 0) {
                    setDataSource(this@MainActivity, android.net.Uri.parse("android.resource://$packageName/$soundResId"))
                } else {
                    setDataSource(this@MainActivity, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM))
                }
                setAudioAttributes(AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .build())
                prepare()
                start()
                setOnCompletionListener {
                    it.release()
                    if (previewPlayer == it) previewPlayer = null
                }
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "Error previewing sound: ${e.message}")
        }
    }
}
