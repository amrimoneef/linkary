import 'dart:io';

import '../entities/modem_firmware_update_entity.dart';

abstract class ModemFirmwareRepository {
  Future<ModemDeviceIdentity> getModemIdentity();

  Future<ModemDeviceIdentity> refreshBatteryStatus(ModemDeviceIdentity identity);

  Future<ModemFirmwareUpdateEntity?> checkAvailableUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  });

  Future<File?> getCachedVerifiedFirmware(ModemFirmwareUpdateEntity update);

  Future<bool> isReleaseSnoozed(String snoozeKey);

  Future<void> snoozeRelease(String snoozeKey, int hours);

  Future<void> clearSnooze(String snoozeKey);

  Stream<FirmwareUpdateProgress> downloadFirmware({
    required ModemFirmwareUpdateEntity update,
  });

  Future<void> cancelDownload();

  Stream<FirmwareUpdateProgress> installCachedFirmware({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  });

  Future<void> reportFirmwareStatus(ModemFirmwareStatusReport report);

  Future<void> flushPendingReports();
}
