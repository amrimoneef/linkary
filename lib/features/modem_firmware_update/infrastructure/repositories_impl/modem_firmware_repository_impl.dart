import 'dart:io';

import '../../domain/entities/modem_firmware_update_entity.dart';
import '../../domain/repositories/modem_firmware_repository.dart';
import '../data_sources/modem_firmware_local_storage.dart';
import '../data_sources/modem_firmware_remote_data_source.dart';
import '../data_sources/modem_local_firmware_data_source.dart';

class ModemFirmwareRepositoryImpl implements ModemFirmwareRepository {
  final ModemFirmwareRemoteDataSource remoteDataSource;
  final ModemLocalFirmwareDataSource localFirmwareDataSource;
  final ModemFirmwareLocalStorage localStorage;

  ModemFirmwareRepositoryImpl({
    required this.remoteDataSource,
    required this.localFirmwareDataSource,
    required this.localStorage,
  });

  @override
  Future<ModemDeviceIdentity> getModemIdentity() {
    return localFirmwareDataSource.getModemIdentity();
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
  Stream<FirmwareUpdateProgress> downloadAndInstallFirmware({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  }) async* {
    // 1. فحص أمان البطارية قبل بدء العملية (مطابق لفحص المودم الرسمي >= 45% أو قيد الشحن)
    if (identity.requiresBatteryCheck && !identity.hasSufficientBattery) {
      throw Exception(
        'بطارية المودم منخفضة (${identity.batteryCapacity}%). يجب أن تكون البطارية 45% على الأقل أو موصلة بالشاحن قبل التحديث.',
      );
    }

    File? downloadedFile;
    try {
      // 2. تنزيل ملف .bin من الخادم الخارجي مع بث التقدم
      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.downloading,
        progress: 0.0,
        message: 'جاري تنزيل ملف التحديث من الخادم...',
      );

      double latestProgress = 0.0;
      final downloadFuture = remoteDataSource.downloadFirmwareFile(
        update: update,
        onProgress: (p) => latestProgress = p,
      );

      while (true) {
        final completed = await Future.any([
          downloadFuture.then((_) => true),
          Future.delayed(const Duration(milliseconds: 200), () => false),
        ]);
        if (completed) {
          downloadedFile = await downloadFuture;
          break;
        }
        yield FirmwareUpdateProgress(
          stage: FirmwareInstallStage.downloading,
          progress: latestProgress,
          message: 'جاري تنزيل ملف التحديث (${(latestProgress * 100).round()}%)...',
        );
      }

      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.downloading,
        progress: 1.0,
        message: 'اكتمل تنزيل ملف التحديث.',
      );

      // 3. التحقق من سلامة الملف عبر SHA-256
      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.verifying,
        progress: 1.0,
        message: 'جاري التحقق من سلامة ملف التحديث...',
      );

      final isValid = await remoteDataSource.verifyFileSha256(
        downloadedFile,
        update.fileSha256,
      );
      if (!isValid) {
        throw Exception('ملف التحديث تالف أو غير مكتمل (فشل فحص SHA-256).');
      }

      // 4. رفع الملف إلى المودم عبر /file.cgi?Action=Upload&file=upgrade
      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.uploadingToModem,
        progress: 0.0,
        message: 'جاري إرسال التحديث إلى المودم...',
      );

      double uploadProgress = 0.0;
      final uploadFuture = localFirmwareDataSource.uploadFirmwareFile(
        downloadedFile,
        onProgress: (p) => uploadProgress = p,
      );

      while (true) {
        final completed = await Future.any([
          uploadFuture.then((_) => true),
          Future.delayed(const Duration(milliseconds: 200), () => false),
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

      // 5. متابعة تثبيت المودم للتحديث عبر ota -> new_query
      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.flashing,
        progress: 1.0,
        message: 'جاري تثبيت التحديث داخل المودم، لا تقم بإطفائه...',
      );

      await localFirmwareDataSource.waitForFlashCompletion();

      // 6. مسح حالة التأجيل وإعادة تشغيل المودم
      await localStorage.clearSnooze(update.snoozeKey);

      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.rebooting,
        progress: 1.0,
        message: 'تم التحديث بنجاح! جاري إعادة تشغيل المودم...',
      );

      await localFirmwareDataSource.rebootModem();

      yield const FirmwareUpdateProgress(
        stage: FirmwareInstallStage.completed,
        progress: 1.0,
        message: 'تم إرسال أمر إعادة التشغيل بنجاح.',
      );
    } finally {
      if (downloadedFile != null && await downloadedFile.exists()) {
        try {
          await downloadedFile.delete();
        } catch (_) {}
      }
    }
  }
}
