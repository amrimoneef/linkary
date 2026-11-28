import 'dart:io';

import '../entities/modem_firmware_update_entity.dart';
import '../repositories/modem_firmware_repository.dart';

class ModemFirmwareCheckResult {
  final ModemFirmwareUpdateEntity? update;
  final ModemDeviceIdentity identity;
  final bool isSnoozed;
  final File? cachedFirmwareFile;

  const ModemFirmwareCheckResult({
    required this.update,
    required this.identity,
    required this.isSnoozed,
    this.cachedFirmwareFile,
  });

  bool get isDownloadedAndReady => cachedFirmwareFile != null;
}

class CheckModemFirmwareUpdateUseCase {
  final ModemFirmwareRepository repository;

  CheckModemFirmwareUpdateUseCase({required this.repository});

  Future<ModemFirmwareCheckResult> execute({
    required String androidVersion,
    required int androidSdk,
    required String appVersion,
    bool ignoreSnooze = false,
  }) async {
    final identity = await repository.getModemIdentity();
    final update = await repository.checkAvailableUpdate(
      androidVersion: androidVersion,
      androidSdk: androidSdk,
      modemIdentity: identity,
      appVersion: appVersion,
    );

    if (update == null) {
      return ModemFirmwareCheckResult(
        update: null,
        identity: identity,
        isSnoozed: false,
      );
    }

    final cachedFile = await repository.getCachedVerifiedFirmware(update);
    final snoozed = ignoreSnooze ? false : await repository.isReleaseSnoozed(update.snoozeKey);

    return ModemFirmwareCheckResult(
      update: update,
      identity: identity,
      isSnoozed: snoozed,
      cachedFirmwareFile: cachedFile,
    );
  }
}
