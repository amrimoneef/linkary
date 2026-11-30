enum FirmwareInstallStage {
  idle,
  checking,
  downloading,
  verifying,
  readyToInstall,
  uploadingToModem,
  flashing,
  rebooting,
  completed,
  failed,
}

enum ModemFirmwareReportStatus {
  started('started'),
  downloaded('downloaded'),
  flashedSuccess('flashed_success'),
  failed('failed');

  final String apiValue;
  const ModemFirmwareReportStatus(this.apiValue);
}

class ModemFirmwareStatusReport {
  final int releaseId;
  final ModemFirmwareReportStatus status;
  final String sourceHost;
  final String modemImei;
  final String modemSn;
  final String modemModel;
  final String fromVersion;
  final String toVersion;
  final String androidVersion;
  final int androidSdk;
  final String appVersion;
  final int? durationSeconds;
  final String? errorCode;
  final String? errorMessage;

  const ModemFirmwareStatusReport({
    required this.releaseId,
    required this.status,
    this.sourceHost = '',
    this.modemImei = '',
    this.modemSn = '',
    this.modemModel = '',
    this.fromVersion = '',
    this.toVersion = '',
    this.androidVersion = '',
    this.androidSdk = 0,
    this.appVersion = '',
    this.durationSeconds,
    this.errorCode,
    this.errorMessage,
  });

  Map<String, dynamic> toApiPayload() {
    final cleanImei = ModemDeviceIdentity.normalizeImei(modemImei);
    final cleanErrorMsg = (errorMessage ?? '').trim();
    final boundedErrorMsg = cleanErrorMsg.length > 500
        ? cleanErrorMsg.substring(0, 500)
        : cleanErrorMsg;

    return <String, dynamic>{
      'release_id': releaseId,
      'status': status.apiValue,
      if (cleanImei.isNotEmpty) 'modem_imei': cleanImei,
      if (modemSn.trim().isNotEmpty) 'modem_sn': modemSn.trim(),
      if (modemModel.trim().isNotEmpty) 'modem_model': modemModel.trim(),
      if (fromVersion.trim().isNotEmpty) 'from_version': fromVersion.trim(),
      if (toVersion.trim().isNotEmpty) 'to_version': toVersion.trim(),
      if (androidVersion.trim().isNotEmpty)
        'android_version': androidVersion.trim(),
      if (androidSdk > 0) 'android_sdk': androidSdk,
      if (appVersion.trim().isNotEmpty) 'app_version': appVersion.trim(),
      if (durationSeconds != null && durationSeconds! >= 0)
        'duration_seconds': durationSeconds,
      if (status == ModemFirmwareReportStatus.failed &&
          (errorCode ?? '').trim().isNotEmpty)
        'error_code': errorCode!.trim(),
      if (status == ModemFirmwareReportStatus.failed &&
          boundedErrorMsg.isNotEmpty)
        'error_message': boundedErrorMsg,
    };
  }
}

class FirmwareUpdateProgress {
  final FirmwareInstallStage stage;
  final double progress;
  final String message;
  final int receivedBytes;
  final int totalBytes;
  final int speedBytesPerSec;

  const FirmwareUpdateProgress({
    required this.stage,
    required this.progress,
    required this.message,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
  });
}

class ModemDeviceIdentity {
  static final RegExp _validImeiRegex = RegExp(r'^\d{15}$');

  final String swVersion;
  final String hwVersion;
  final String serialNumber;
  final String imei;
  final String modelCode;
  final String deviceType;
  final String platform;
  final int batteryCapacity;
  final bool isCharging;

  const ModemDeviceIdentity({
    required this.swVersion,
    required this.hwVersion,
    required this.serialNumber,
    this.imei = '',
    required this.modelCode,
    required this.deviceType,
    required this.platform,
    required this.batteryCapacity,
    required this.isCharging,
  });

  /// تنظيف والتحقق من صيغة IMEI المكونة من 15 رقماً، وإرجاع نص فارغ إن كان غير متوفر أو غير صالح.
  static String normalizeImei(String? raw) {
    if (raw == null) return '';
    final digits = raw.trim().replaceAll(RegExp(r'[\s\-]'), '');
    return _validImeiRegex.hasMatch(digits) ? digits : '';
  }

  bool get requiresBatteryCheck =>
      deviceType.toLowerCase() != 'wingle' && deviceType.toLowerCase() != 'dongle';

  /// قاعدة أمان صارمة: لا يُسمح بالتحديث إلا إذا كانت البطارية 45% فأعلى حتى مع توصيل الشاحن.
  bool get hasSufficientBattery => batteryCapacity >= 45;

  ModemDeviceIdentity copyWith({
    int? batteryCapacity,
    bool? isCharging,
    String? imei,
  }) {
    return ModemDeviceIdentity(
      swVersion: swVersion,
      hwVersion: hwVersion,
      serialNumber: serialNumber,
      imei: imei ?? this.imei,
      modelCode: modelCode,
      deviceType: deviceType,
      platform: platform,
      batteryCapacity: batteryCapacity ?? this.batteryCapacity,
      isCharging: isCharging ?? this.isCharging,
    );
  }
}

class ModemFirmwareUpdateEntity {
  final int releaseId;
  final String title;
  final String message;
  final String? targetAndroidVersion;
  final int? minAndroidSdk;
  final int? maxAndroidSdk;
  final String modemModel;
  final String targetModemVersion;
  final String currentModemVersion;
  final String downloadUrl;
  final String fileName;
  final int fileSize;
  final String fileSha256;
  final bool isMandatory;
  final int remindAfterHours;
  final String sourceHost;

  const ModemFirmwareUpdateEntity({
    required this.releaseId,
    required this.title,
    required this.message,
    this.targetAndroidVersion,
    this.minAndroidSdk,
    this.maxAndroidSdk,
    required this.modemModel,
    required this.targetModemVersion,
    required this.currentModemVersion,
    required this.downloadUrl,
    required this.fileName,
    required this.fileSize,
    required this.fileSha256,
    required this.isMandatory,
    required this.remindAfterHours,
    this.sourceHost = '',
  });

  String get snoozeKey =>
      sourceHost.isEmpty ? '$releaseId' : '${sourceHost}_$releaseId';

  bool get isFromTestServer => sourceHost.toLowerCase().startsWith('test.');
}
