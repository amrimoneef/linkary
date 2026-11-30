import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../../../../core/network/session_heartbeat_service.dart';
import '../../../../core/utils/session_helper.dart';
import '../../../dashboard/presentation/controllers/dashboard_controller.dart';
import '../../../modem_auth/presentation/controllers/auth_controller.dart';
import '../../domain/entities/modem_firmware_update_entity.dart';
import '../../domain/repositories/modem_firmware_repository.dart';
import '../data_sources/modem_firmware_cache_storage.dart';
import '../data_sources/modem_firmware_local_storage.dart';
import '../data_sources/modem_firmware_remote_data_source.dart';
import '../data_sources/modem_local_firmware_data_source.dart';
import '../services/firmware_background_download_bridge.dart';

class ModemFirmwareRepositoryImpl implements ModemFirmwareRepository {
  final ModemFirmwareRemoteDataSource remoteDataSource;
  final ModemLocalFirmwareDataSource localFirmwareDataSource;
  final ModemFirmwareLocalStorage localStorage;
  final ModemFirmwareCacheStorage cacheStorage;
  final FirmwareBackgroundDownloadBridge backgroundBridge;

  ModemFirmwareRepositoryImpl({
    required this.remoteDataSource,
    required this.localFirmwareDataSource,
    required this.localStorage,
    required this.cacheStorage,
    required this.backgroundBridge,
  });

  @override
  Future<ModemDeviceIdentity> getModemIdentity() {
    return localFirmwareDataSource.getModemIdentity();
  }

  @override
  Future<ModemDeviceIdentity> refreshBatteryStatus(ModemDeviceIdentity identity) {
    return localFirmwareDataSource.refreshBatteryStrict(identity);
  }

  @override
  Future<ModemFirmwareUpdateEntity?> checkAvailableUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  }) {
    return remoteDataSource.checkForUpdate(
      androidVersion: androidVersion,
      androidSdk: androidSdk,
      modemIdentity: modemIdentity,
      appVersion: appVersion,
    );
  }

  @override
  Future<File?> getCachedVerifiedFirmware(ModemFirmwareUpdateEntity update) {
    return cacheStorage.getVerifiedCachedFile(update);
  }

  @override
  Future<bool> isReleaseSnoozed(String snoozeKey) {
    return localStorage.isSnoozed(snoozeKey);
  }

  @override
  Future<void> snoozeRelease(String snoozeKey, int hours) {
    return localStorage.snoozeRelease(snoozeKey, hours);
  }

  @override
  Future<void> clearSnooze(String snoozeKey) {
    return localStorage.clearSnooze(snoozeKey);
  }

  @override
  Stream<FirmwareUpdateProgress> downloadFirmware({
    required ModemFirmwareUpdateEntity update,
  }) async* {
    // 1. تنزيل لمرة واحدة فقط: إن وُجد الملف سليماً محلياً نتخطى التنزيل فوراً
    final existingVerified = await cacheStorage.getVerifiedCachedFile(update);
    if (existingVerified != null) {
      final sz = await existingVerified.length();
      yield FirmwareUpdateProgress(
        stage: FirmwareInstallStage.readyToInstall,
        progress: 1.0,
        message: 'ملف التحديث جاهز وموثق على جهازك.',
        receivedBytes: sz,
        totalBytes: sz,
      );
      return;
    }

    await cacheStorage.cleanupStaleFiles(update);
    final targetFile = await cacheStorage.targetFileFor(update);
    final partFile = await cacheStorage.partFileFor(update);

    // 2. على Android 14+ نستخدم نظام User-Initiated Data Transfer (JobScheduler) الرسمي
    final uidtScheduled = await backgroundBridge.startUidtDownload(
      update: update,
      targetFile: targetFile,
      partFile: partFile,
    );

    if (uidtScheduled) {
      yield FirmwareUpdateProgress(
        stage: FirmwareInstallStage.downloading,
        progress: 0.0,
        message: 'جاري تنزيل التحديث في الخلفية...',
        totalBytes: update.fileSize,
      );

      await for (final event in backgroundBridge.watchUidtEvents()) {
        yield event;
        if (event.stage == FirmwareInstallStage.readyToInstall ||
            event.stage == FirmwareInstallStage.idle) {
          return;
        }
        if (event.stage == FirmwareInstallStage.failed) {
          throw Exception(event.message);
        }
      }
      return;
    }

    // 3. على Android 7–13 (أو المنصات الأخرى): تنزيل استكمالي مع WakeLock/WifiLock + WorkManager احتياطي
    await backgroundBridge.acquireTransferLocks();
    await backgroundBridge.scheduleWorkManagerFallback(
      update: update,
      targetFile: targetFile,
      partFile: partFile,
    );

    try {
      int latestReceived = await partFile.exists() ? await partFile.length() : 0;
      int latestTotal = update.fileSize;
      int latestSpeed = 0;

      yield FirmwareUpdateProgress(
        stage: FirmwareInstallStage.downloading,
        progress: latestTotal > 0 ? (latestReceived / latestTotal).clamp(0.0, 1.0) : 0.0,
        message: latestReceived > 0
            ? 'جاري استئناف تنزيل التحديث...'
            : 'جاري تنزيل ملف التحديث...',
        receivedBytes: latestReceived,
        totalBytes: latestTotal,
      );

      final downloadFuture = remoteDataSource.downloadResumableToPath(
        downloadUrl: update.downloadUrl,
        targetFile: targetFile,
        partFile: partFile,
        expectedSize: update.fileSize,
        expectedSha256: update.fileSha256,
        onProgress: (rec, tot, spd) {
          latestReceived = rec;
          latestTotal = tot;
          latestSpeed = spd;
        },
      );

      int lastNotifMs = 0;
      while (true) {
        final completed = await Future.any([
          downloadFuture.then((_) => true),
          Future.delayed(const Duration(milliseconds: 350), () => false),
        ]);
        if (completed) {
          await downloadFuture;
          break;
        }
        final pct = latestTotal > 0 ? (latestReceived / latestTotal).clamp(0.0, 1.0) : 0.0;
        yield FirmwareUpdateProgress(
          stage: FirmwareInstallStage.downloading,
          progress: pct,
          message: 'جاري تنزيل ملف التحديث...',
          receivedBytes: latestReceived,
          totalBytes: latestTotal,
          speedBytesPerSec: latestSpeed,
        );

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastNotifMs >= 1000) {
          lastNotifMs = nowMs;
          unawaited(
            FirmwareBackgroundDownloadBridge.showLocalProgressNotification(
              title: update.title,
              receivedBytes: latestReceived,
              totalBytes: latestTotal,
              speedBps: latestSpeed,
            ),
          );
        }
      }

      await backgroundBridge.cancelWorkManagerFallback();
      await FirmwareBackgroundDownloadBridge.showLocalCompletedNotification(
        title: update.title,
      );

      final finalSize = await targetFile.length();
      yield FirmwareUpdateProgress(
        stage: FirmwareInstallStage.readyToInstall,
        progress: 1.0,
        message: 'تم تنزيل التحديث والتحقق منه بنجاح.',
        receivedBytes: finalSize,
        totalBytes: finalSize,
      );
    } catch (e) {
      await FirmwareBackgroundDownloadBridge.clearProgressNotification();
      rethrow;
    } finally {
      await backgroundBridge.releaseTransferLocks();
    }
  }

  @override
  Future<void> cancelDownload() async {
    remoteDataSource.requestCancelDownload();
    await backgroundBridge.cancelNativeDownload();
    await FirmwareBackgroundDownloadBridge.clearProgressNotification();
  }

  @override
  Stream<FirmwareUpdateProgress> installCachedFirmware({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  }) async* {
    // 1. فحص حديث وصارم لبطارية المودم (>= 45% دائماً حتى مع الشاحن)
    final freshIdentity = await localFirmwareDataSource.refreshBatteryStrict(identity);
    if (freshIdentity.requiresBatteryCheck && !freshIdentity.hasSufficientBattery) {
      throw Exception(
        'بطارية المودم حالياً ${freshIdentity.batteryCapacity}%. لا يُسمح ببدء التحديث إلا عندما تكون البطارية 45% فأعلى حتى لو كان متصلاً بالشاحن.',
      );
    }

    // 2. التحقق من وجود وسلامة ملف التحديث المحفوظ محلياً
    yield const FirmwareUpdateProgress(
      stage: FirmwareInstallStage.verifying,
      progress: 1.0,
      message: 'جاري التحقق من سلامة ملف التحديث...',
    );

    final cachedFile = await cacheStorage.getVerifiedCachedFile(update);
    if (cachedFile == null) {
      throw Exception('ملف التحديث غير موجود أو غير مكتمل، يرجى تنزيله أولاً.');
    }

    // 3. عزل المودم عن أي طلبات خلفية أثناء الرفع والتثبيت الحرج + تثبيت العملية على شبكة واي فاي المودم
    _setModemBusyState(true);
    await Future.delayed(const Duration(milliseconds: 250));
    await backgroundBridge.setKeepScreenOn(true);
    await backgroundBridge.acquireTransferLocks();
    await backgroundBridge.bindProcessToModemWifi(true);
    final wifiDiag = await backgroundBridge.getModemWifiDiagnostics();
    final isHotspot = wifiDiag['isHotspotEnabled'] == true;
    final txMbps = (wifiDiag['txLinkSpeedMbps'] as num?)?.toInt() ?? -1;
    final preferResilientWifi = isHotspot || (txMbps > 0 && txMbps <= 20);
    final solSocket = (wifiDiag['solSocket'] as num?)?.toInt();
    final soSndbuf = (wifiDiag['soSndbuf'] as num?)?.toInt();
    await localFirmwareDataSource.clearFailedState();

    bool completedReboot = false;
    try {
      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.uploadingToModem,
        progress: 0.0,
        message: 'جاري إرسال التحديث إلى المودم...',
      );

      double uploadProgress = 0.0;
      final uploadFuture = localFirmwareDataSource.uploadFirmwareFile(
        cachedFile,
        onProgress: (p) => uploadProgress = p,
        preferResilientWifi: preferResilientWifi,
        solSocket: solSocket,
        soSndbuf: soSndbuf,
      );

      while (true) {
        final completed = await Future.any([
          uploadFuture.then((_) => true),
          Future.delayed(const Duration(milliseconds: 250), () => false),
        ]);
        if (completed) {
          await uploadFuture;
          break;
        }
        yield FirmwareUpdateProgress(
          stage: FirmwareInstallStage.uploadingToModem,
          progress: uploadProgress,
          message: 'جاري رفع التحديث للمودم (${(uploadProgress * 100).round()}%)...',
        );
      }

      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.flashing,
        progress: 1.0,
        message: 'جاري تثبيت التحديث داخل المودم، لا تقم بإطفائه أو فصل الواي فاي...',
      );

      await localFirmwareDataSource.waitForFlashCompletion();

      await localStorage.clearSnooze(update.snoozeKey);
      completedReboot = true;

      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.rebooting,
        progress: 1.0,
        message: 'تم التحديث بنجاح! جاري إعادة تشغيل المودم...',
      );

      await localFirmwareDataSource.rebootModem();
      // فك ربط العملية بشبكة واي فاي المودم فور إرسال أمر إعادة التشغيل حتى يتمكن الهاتف من إرسال تقرير النجاح عبر أي شبكة متاحة
      await backgroundBridge.bindProcessToModemWifi(false);

      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.completed,
        progress: 1.0,
        message: 'تم إرسال أمر إعادة التشغيل بنجاح.',
      );
    } finally {
      await backgroundBridge.bindProcessToModemWifi(false);
      await backgroundBridge.setKeepScreenOn(false);
      await backgroundBridge.releaseTransferLocks();
      if (!completedReboot) {
        _setModemBusyState(false);
      }
    }
  }

  @override
  Future<void> reportFirmwareStatus(ModemFirmwareStatusReport report) async {
    try {
      final payload = report.toApiPayload();
      final result = await remoteDataSource.sendTelemetryReport(
        payload,
        sourceHost: report.sourceHost,
      );
      if (result == FirmwareReportDeliveryStatus.retryLater) {
        await localStorage.enqueuePendingReport(
          sourceHost: report.sourceHost,
          payload: payload,
        );
      }
    } catch (e) {
      debugPrint('ℹ️ [ModemFirmwareRepo] Telemetry report skipped: $e');
    }
  }

  @override
  Future<void> flushPendingReports() async {
    try {
      final pending = await localStorage.getPendingReports();
      if (pending.isEmpty) return;

      final remaining = <Map<String, dynamic>>[];
      bool networkBlocked = false;

      for (int i = 0; i < pending.length; i++) {
        final entry = pending[i];
        if (networkBlocked) {
          remaining.add(entry);
          continue;
        }
        final payload = entry['payload'];
        if (payload is! Map) continue;

        final host = (entry['source_host'] ?? '').toString();
        final status = await remoteDataSource.sendTelemetryReport(
          Map<String, dynamic>.from(payload),
          sourceHost: host,
        );
        if (status == FirmwareReportDeliveryStatus.retryLater) {
          remaining.add(entry);
          networkBlocked = true;
        }
      }

      await localStorage.savePendingReports(remaining);
    } catch (e) {
      debugPrint('ℹ️ [ModemFirmwareRepo] Flush pending reports skipped: $e');
    }
  }

  void _setModemBusyState(bool busy) {
    SessionHelper.isFirmwareInstallInProgress = busy;
    try {
      if (Get.isRegistered<DashboardController>()) {
        final dash = Get.find<DashboardController>();
        if (busy) {
          dash.pausePollingForFirmwareUpdate();
        } else {
          dash.resumePollingAfterFirmwareUpdate();
        }
      }
    } catch (_) {}

    try {
      if (Get.isRegistered<SessionHeartbeatService>()) {
        final hb = Get.find<SessionHeartbeatService>();
        if (busy) {
          hb.pause();
        } else {
          hb.resume();
        }
      }
    } catch (_) {}

    try {
      if (Get.isRegistered<AuthController>()) {
        Get.find<AuthController>().setFirmwareUpdateInProgress(busy);
      }
    } catch (_) {}
  }
}
