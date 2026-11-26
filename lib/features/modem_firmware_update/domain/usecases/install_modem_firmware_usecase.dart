import '../entities/modem_firmware_update_entity.dart';
import '../repositories/modem_firmware_repository.dart';

class InstallModemFirmwareUseCase {
  final ModemFirmwareRepository repository;

  InstallModemFirmwareUseCase({required this.repository});

  Stream<FirmwareUpdateProgress> execute({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  }) {
    return repository.downloadAndInstallFirmware(
      update: update,
      identity: identity,
    );
  }
}
