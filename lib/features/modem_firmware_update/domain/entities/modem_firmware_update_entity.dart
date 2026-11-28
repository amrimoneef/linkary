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
  final String swVersion;
  final String hwVersion;
  final String serialNumber;
  final String modelCode;
  final String deviceType;
  final String platform;
  final int batteryCapacity;
  final bool isCharging;

  const ModemDeviceIdentity({
    required this.swVersion,
    required this.hwVersion,
    required this.serialNumber,
    required this.modelCode,
    required this.deviceType,
    required this.platform,
    required this.batteryCapacity,
    required this.isCharging,
  });

  bool get requiresBatteryCheck =>
      deviceType.toLowerCase() != 'wingle' && deviceType.toLowerCase() != 'dongle';

  /// قاعدة أمان صارمة: لا يُسمح بالتحديث إلا إذا كانت البطارية 45% فأعلى حتى مع توصيل الشاحن.
  bool get hasSufficientBattery => batteryCapacity >= 45;

  ModemDeviceIdentity copyWith({
    int? batteryCapacity,
    bool? isCharging,
  }) {
    return ModemDeviceIdentity(
      swVersion: swVersion,
      hwVersion: hwVersion,
      serialNumber: serialNumber,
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
