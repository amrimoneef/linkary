import '../entities/modem_firmware_update_entity.dart';
import '../repositories/modem_firmware_repository.dart';

class DownloadModemFirmwareUseCase {
  final ModemFirmwareRepository repository;

  DownloadModemFirmwareUseCase({required this.repository});

  Stream<FirmwareUpdateProgress> execute({
    required ModemFirmwareUpdateEntity update,
  }) {
    return repository.downloadFirmware(update: update);
  }

  Future<void> cancel() => repository.cancelDownload();
}
