import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../../domain/entities/modem_firmware_update_entity.dart';
import '../data_sources/modem_firmware_cache_storage.dart';
import '../data_sources/modem_firmware_remote_data_source.dart';

const String firmwareDownloadWorkTask = 'modemFirmwareDownloadTask';

class FirmwareBackgroundDownloadBridge {
  static const MethodChannel _methodChannel =
      MethodChannel('com.linkary/firmware_download');
  static const EventChannel _eventChannel =
      EventChannel('com.linkary/firmware_download_events');

  static const int _progressNotificationId = 9101;
  static const int _completedNotificationId = 9102;
  static const String _channelId = 'modem_firmware_download_channel_v2';
  static const String _completedChannelId = 'modem_firmware_completed_channel';
  static const String firmwareNotificationPayload = 'firmware_update';

  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  static bool _notifInitialized = false;
  static VoidCallback? _onNotificationTapCallback;
  static bool _pendingTapInMemory = false;

  static void registerNotificationTapCallback(VoidCallback callback) {
    _onNotificationTapCallback = callback;
    if (_pendingTapInMemory) {
      _pendingTapInMemory = false;
      callback();
    }
  }

  static void handleNotificationPayload(String? payload) {
    if (payload != firmwareNotificationPayload) return;
    final cb = _onNotificationTapCallback;
    if (cb != null) {
      _pendingTapInMemory = false;
      cb();
    } else {
      _pendingTapInMemory = true;
    }
  }

  static bool consumePendingMemoryTap() {
    if (!_pendingTapInMemory) return false;
    _pendingTapInMemory = false;
    return true;
  }

  Future<bool> consumePendingLocalLaunchTap() async {
    if (consumePendingMemoryTap()) return true;
    if (!Platform.isAndroid) return false;
    try {
      final details = await _notificationsPlugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true &&
          details?.notificationResponse?.payload == firmwareNotificationPayload) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<void> _ensureChannelAndInitIfNeeded({
    bool forceInitialize = false,
  }) async {
    if (forceInitialize && !_notifInitialized) {
      const androidSettings =
          AndroidInitializationSettings('@drawable/ic_notification');
      const initSettings = InitializationSettings(android: androidSettings);
      await _notificationsPlugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          handleNotificationPayload(response.payload);
        },
      );
      _notifInitialized = true;
    }

    try {
      final androidPlugin = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          'تحديثات نظام المودم',
          description: 'متابعة تنزيل ملف تحديث نظام المودم في الخلفية',
          importance: Importance.defaultImportance,
          playSound: false,
          enableVibration: false,
          showBadge: false,
        ),
      );
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          _completedChannelId,
          'اكتمال تنزيل تحديث المودم',
          description: 'إشعار جاهزية ملف التحديث للتثبيت على المودم',
          importance: Importance.high,
        ),
      );
    } catch (_) {}
  }

  /// محاولة تشغيل التنزيل عبر Android 14+ User-Initiated Data Transfer (JobScheduler).
  /// يُرجع true على Android 14+ عند نجاح الجدولة، وfalse على الإصدارات الأقدم للانتقال للمسار البديل.
  Future<bool> startUidtDownload({
    required ModemFirmwareUpdateEntity update,
    required File targetFile,
    required File partFile,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final started = await _methodChannel.invokeMethod<bool>('startUidtDownload', {
        'releaseId': update.releaseId,
        'downloadUrl': update.downloadUrl,
        'targetPath': targetFile.path,
        'partPath': partFile.path,
        'fileSize': update.fileSize,
        'fileSha256': update.fileSha256,
        'title': update.title,
      });
      return started == true;
    } catch (e) {
      debugPrint('ℹ️ [FirmwareBridge] UIDT fallback to Dart+WorkManager: $e');
      return false;
    }
  }

  Stream<FirmwareUpdateProgress> watchUidtEvents() {
    return _eventChannel.receiveBroadcastStream().map((raw) {
      final map = Map<String, dynamic>.from(raw as Map);
      final status = (map['status'] ?? 'idle').toString();
      final progress = (map['progress'] as num?)?.toDouble() ?? 0.0;
      final received = (map['receivedBytes'] as num?)?.toInt() ?? 0;
      final total = (map['totalBytes'] as num?)?.toInt() ?? 0;
      final speed = (map['speedBytesPerSec'] as num?)?.toInt() ?? 0;
      final error = (map['error'] ?? '').toString();

      switch (status) {
        case 'verifying':
          return FirmwareUpdateProgress(
            stage: FirmwareInstallStage.verifying,
            progress: 1.0,
            message: 'جاري التحقق من سلامة ملف التحديث...',
            receivedBytes: received,
            totalBytes: total,
            speedBytesPerSec: 0,
          );
        case 'completed':
          return FirmwareUpdateProgress(
            stage: FirmwareInstallStage.readyToInstall,
            progress: 1.0,
            message: 'تم تنزيل ملف التحديث والتحقق منه بنجاح.',
            receivedBytes: total > 0 ? total : received,
            totalBytes: total > 0 ? total : received,
            speedBytesPerSec: 0,
          );
        case 'cancelled':
          return const FirmwareUpdateProgress(
            stage: FirmwareInstallStage.idle,
            progress: 0.0,
            message: 'تم إلغاء التنزيل.',
          );
        case 'failed':
          return FirmwareUpdateProgress(
            stage: FirmwareInstallStage.failed,
            progress: progress,
            message: error.isNotEmpty ? error : 'تعذر تنزيل ملف التحديث.',
            receivedBytes: received,
            totalBytes: total,
          );
        default:
          return FirmwareUpdateProgress(
            stage: FirmwareInstallStage.downloading,
            progress: progress,
            message: 'جاري تنزيل التحديث في الخلفية...',
            receivedBytes: received,
            totalBytes: total,
            speedBytesPerSec: speed,
          );
      }
    });
  }

  Future<Map<String, dynamic>> getNativeDownloadStatus() async {
    if (!Platform.isAndroid) return {};
    try {
      final res = await _methodChannel.invokeMethod<Map>('getDownloadStatus');
      return res != null ? Map<String, dynamic>.from(res) : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> cancelNativeDownload() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod('cancelDownload');
    } catch (_) {}
    try {
      await Workmanager().cancelByUniqueName(firmwareDownloadWorkTask);
    } catch (_) {}
    try {
      await _notificationsPlugin.cancel(id: _progressNotificationId);
    } catch (_) {}
  }

  /// جدولة WorkManager عادي (بدون foregroundService) كشبكة أمان على Android 7–13
  Future<void> scheduleWorkManagerFallback({
    required ModemFirmwareUpdateEntity update,
    required File targetFile,
    required File partFile,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await Workmanager().registerOneOffTask(
        firmwareDownloadWorkTask,
        firmwareDownloadWorkTask,
        existingWorkPolicy: ExistingWorkPolicy.replace,
        constraints: Constraints(networkType: NetworkType.connected),
        initialDelay: const Duration(seconds: 5),
        inputData: {
          'downloadUrl': update.downloadUrl,
          'targetPath': targetFile.path,
          'partPath': partFile.path,
          'fileSize': update.fileSize,
          'fileSha256': update.fileSha256,
          'title': update.title,
        },
      );
    } catch (e) {
      debugPrint('⚠️ [FirmwareBridge] WorkManager schedule error: $e');
    }
  }

  Future<void> cancelWorkManagerFallback() async {
    if (!Platform.isAndroid) return;
    try {
      await Workmanager().cancelByUniqueName(firmwareDownloadWorkTask);
    } catch (_) {}
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod('setKeepScreenOn', {'enabled': enabled});
    } catch (_) {}
  }

  Future<void> acquireTransferLocks() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod('acquireTransferLocks');
    } catch (_) {}
  }

  Future<void> releaseTransferLocks() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod('releaseTransferLocks');
    } catch (_) {}
  }

  Future<bool> bindProcessToModemWifi(bool enabled) async {
    if (!Platform.isAndroid) return false;
    try {
      final bound = await _methodChannel.invokeMethod<bool>(
        'bindProcessToModemWifi',
        {'enabled': enabled},
      );
      return bound == true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getModemWifiDiagnostics() async {
    if (!Platform.isAndroid) return {};
    try {
      final res =
          await _methodChannel.invokeMethod<Map>('getModemWifiDiagnostics');
      return res != null ? Map<String, dynamic>.from(res) : {};
    } catch (_) {
      return {};
    }
  }

  static Future<void> showLocalProgressNotification({
    required String title,
    required int receivedBytes,
    required int totalBytes,
    required int speedBps,
    bool isBackgroundIsolate = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _ensureChannelAndInitIfNeeded(forceInitialize: isBackgroundIsolate);
      final pct = totalBytes > 0
          ? ((receivedBytes * 100) ~/ totalBytes).clamp(0, 100)
          : 0;
      final recMb = (receivedBytes / (1024 * 1024)).toStringAsFixed(1);
      final totMb = totalBytes > 0
          ? (totalBytes / (1024 * 1024)).toStringAsFixed(1)
          : '--';
      final speedKb = speedBps > 0 ? ' • ${speedBps ~/ 1024} KB/s' : '';

      final androidDetails = AndroidNotificationDetails(
        _channelId,
        'تحديثات نظام المودم',
        channelDescription: 'متابعة تنزيل ملف تحديث نظام المودم',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        playSound: false,
        enableVibration: false,
        silent: true,
        ongoing: true,
        onlyAlertOnce: true,
        showProgress: true,
        maxProgress: 100,
        progress: pct,
        indeterminate: totalBytes <= 0,
        category: AndroidNotificationCategory.progress,
        visibility: NotificationVisibility.public,
      );

      try {
        await _notificationsPlugin.show(
          id: _progressNotificationId,
          title: title.isNotEmpty ? title : 'جاري تنزيل تحديث المودم',
          body: '$recMb / $totMb MB ($pct%)$speedKb',
          notificationDetails: NotificationDetails(android: androidDetails),
        );
      } catch (_) {
        await _ensureChannelAndInitIfNeeded(forceInitialize: true);
        await _notificationsPlugin.show(
          id: _progressNotificationId,
          title: title.isNotEmpty ? title : 'جاري تنزيل تحديث المودم',
          body: '$recMb / $totMb MB ($pct%)$speedKb',
          notificationDetails: NotificationDetails(android: androidDetails),
        );
      }
    } catch (_) {}
  }

  static Future<void> showLocalCompletedNotification({
    required String title,
    bool isBackgroundIsolate = false,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _ensureChannelAndInitIfNeeded(forceInitialize: isBackgroundIsolate);
      await _notificationsPlugin.cancel(id: _progressNotificationId);

      const androidDetails = AndroidNotificationDetails(
        _completedChannelId,
        'اكتمال تنزيل تحديث المودم',
        channelDescription: 'إشعار جاهزية ملف التحديث للتثبيت على المودم',
        importance: Importance.high,
        priority: Priority.high,
        autoCancel: true,
        visibility: NotificationVisibility.public,
      );

      try {
        await _notificationsPlugin.show(
          id: _completedNotificationId,
          title: 'اكتمل تنزيل تحديث المودم',
          body: '$title — افتح التطبيق لبدء التثبيت بأمان',
          notificationDetails: const NotificationDetails(android: androidDetails),
          payload: firmwareNotificationPayload,
        );
      } catch (_) {
        await _ensureChannelAndInitIfNeeded(forceInitialize: true);
        await _notificationsPlugin.show(
          id: _completedNotificationId,
          title: 'اكتمل تنزيل تحديث المودم',
          body: '$title — افتح التطبيق لبدء التثبيت بأمان',
          notificationDetails: const NotificationDetails(android: androidDetails),
          payload: firmwareNotificationPayload,
        );
      }
    } catch (_) {}
  }

  static Future<void> clearProgressNotification() async {
    if (!Platform.isAndroid) return;
    try {
      await _notificationsPlugin.cancel(id: _progressNotificationId);
    } catch (_) {}
  }

  /// تنفيذ مهمة التنزيل في الخلفية عبر WorkManager (على Android 7–13)
  static Future<bool> runWorkmanagerDownloadTask(
    Map<String, dynamic>? inputData,
  ) async {
    if (inputData == null) return true;
    final downloadUrl = (inputData['downloadUrl'] ?? '').toString();
    final targetPath = (inputData['targetPath'] ?? '').toString();
    final partPath = (inputData['partPath'] ?? '').toString();
    final fileSize = (inputData['fileSize'] as num?)?.toInt() ?? 0;
    final fileSha256 = (inputData['fileSha256'] ?? '').toString();
    final title = (inputData['title'] ?? 'تحديث نظام المودم').toString();

    if (downloadUrl.isEmpty || targetPath.isEmpty || partPath.isEmpty) {
      return true;
    }

    final targetFile = File(targetPath);
    final partFile = File(partPath);
    if (await ModemFirmwareCacheStorage.verifyFile(
      targetFile,
      expectedSize: fileSize,
      expectedSha256: fileSha256,
    )) {
      return true;
    }

    final remote = ModemFirmwareRemoteDataSource();
    int lastNotifMs = 0;

    try {
      await remote.downloadResumableToPath(
        downloadUrl: downloadUrl,
        targetFile: targetFile,
        partFile: partFile,
        expectedSize: fileSize,
        expectedSha256: fileSha256,
        onProgress: (received, total, speed) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (nowMs - lastNotifMs >= 1000) {
            lastNotifMs = nowMs;
            showLocalProgressNotification(
              title: title,
              receivedBytes: received,
              totalBytes: total,
              speedBps: speed,
              isBackgroundIsolate: true,
            );
          }
        },
      );
      await showLocalCompletedNotification(
        title: title,
        isBackgroundIsolate: true,
      );
      return true;
    } catch (e) {
      await clearProgressNotification();
      debugPrint('⚠️ [FirmwareWorkManager] Background download paused/failed: $e');
      return false; // يطلب WorkManager إعادة المحاولة لاحقاً مع بقاء ملف .part
    }
  }
}
