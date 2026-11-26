import '../../domain/entities/modem_firmware_update_entity.dart';

class ModemFirmwareUpdateModel extends ModemFirmwareUpdateEntity {
  const ModemFirmwareUpdateModel({
    required super.releaseId,
    required super.title,
    required super.message,
    super.targetAndroidVersion,
    super.minAndroidSdk,
    super.maxAndroidSdk,
    required super.modemModel,
    required super.targetModemVersion,
    required super.currentModemVersion,
    required super.downloadUrl,
    required super.fileName,
    required super.fileSize,
    required super.fileSha256,
    required super.isMandatory,
    required super.remindAfterHours,
    super.sourceHost,
  });

  factory ModemFirmwareUpdateModel.fromJson(
    Map<String, dynamic> json, {
    String fallbackCurrentVersion = '',
    String sourceOrigin = '',
    String sourceHost = '',
  }) {
    final rawDownloadUrl = (json['download_url'] as String?)?.trim() ?? '';
    final resolvedDownloadUrl = _resolveDownloadUrl(rawDownloadUrl, sourceOrigin);

    return ModemFirmwareUpdateModel(
      releaseId: _parseInt(json['release_id']) ?? _parseInt(json['id']) ?? 0,
      title: (json['title'] as String?)?.trim().isNotEmpty == true
          ? (json['title'] as String).trim()
          : 'تحديث جديد لنظام المودم',
      message: (json['message'] as String?)?.trim() ?? '',
      targetAndroidVersion: json['target_android_version']?.toString(),
      minAndroidSdk: _parseInt(json['min_android_sdk']),
      maxAndroidSdk: _parseInt(json['max_android_sdk']),
      modemModel: (json['modem_model'] as String?)?.trim() ?? '*',
      targetModemVersion: (json['target_modem_version'] as String?)?.trim() ?? '',
      currentModemVersion: (json['current_modem_version'] as String?)?.trim().isNotEmpty == true
          ? (json['current_modem_version'] as String).trim()
          : fallbackCurrentVersion,
      downloadUrl: resolvedDownloadUrl,
      fileName: (json['file_name'] as String?)?.trim() ?? 'firmware.bin',
      fileSize: _parseInt(json['file_size']) ?? 0,
      fileSha256: (json['file_sha256'] as String?)?.trim().toLowerCase() ?? '',
      isMandatory: json['is_mandatory'] == true || json['is_mandatory'] == 1,
      remindAfterHours: _parseInt(json['remind_after_hours']) ?? 24,
      sourceHost: sourceHost,
    );
  }

  static String _resolveDownloadUrl(String rawUrl, String sourceOrigin) {
    if (rawUrl.isEmpty) return '';
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      return rawUrl;
    }
    if (sourceOrigin.isNotEmpty) {
      return Uri.parse(sourceOrigin).resolve(rawUrl).toString();
    }
    return rawUrl;
  }

  static int? _parseInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    return int.tryParse(value.toString());
  }
}
