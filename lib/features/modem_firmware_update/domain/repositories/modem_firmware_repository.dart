import '../entities/modem_firmware_update_entity.dart';

abstract class ModemFirmwareRepository {
  Future<ModemDeviceIdentity> getModemIdentity();

  Future<ModemFirmwareUpdateEntity?> checkAvailableUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  });

  Future<bool> isReleaseSnoozed(String snoozeKey);

  Future<void> snoozeRelease(String snoozeKey, int hours);

  Future<void> clearSnooze(String snoozeKey);

  Stream<FirmwareUpdateProgress> downloadAndInstallFirmware({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  });
}
