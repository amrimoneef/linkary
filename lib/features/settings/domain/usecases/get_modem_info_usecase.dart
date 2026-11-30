import '../entities/modem_info_entity.dart';
import '../repositories/settings_repository.dart';

/// حالة استخدام لجلب معلومات المودم الحالية (IMEI، الرقم التسلسلي، الإصدارات، والحالة).
class GetModemInfoUseCase {
  final SettingsRepository repository;

  GetModemInfoUseCase(this.repository);

  Future<ModemInfoEntity> execute() {
    return repository.getModemInfo();
  }
}
