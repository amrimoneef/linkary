/// كيان بيانات "حول المودم" الذي يجمع هوية الجهاز وإصدار النظام وحالة الاتصال الحالية.
class ModemInfoEntity {
  final String imei;
  final String serialNumber;
  final String modelCode;
  final String imsi;
  final String swVersion;
  final String hwVersion;
  final String deviceType;
  final String platform;
  final String domain;
  final String networkName;
  final String networkType;
  final String ipv4Ip;
  final String phoneNumber;
  final int batteryCapacity;
  final bool isCharging;
  final bool isDataConnected;

  const ModemInfoEntity({
    required this.imei,
    required this.serialNumber,
    required this.modelCode,
    required this.imsi,
    required this.swVersion,
    required this.hwVersion,
    required this.deviceType,
    required this.platform,
    required this.domain,
    this.networkName = '',
    this.networkType = '',
    this.ipv4Ip = '',
    this.phoneNumber = '',
    this.batteryCapacity = -1,
    this.isCharging = false,
    this.isDataConnected = false,
  });

  bool get hasImei => imei.trim().isNotEmpty;

  bool get hasConnectionDetails =>
      (networkName.trim().isNotEmpty && networkName != 'Unknown') ||
      (networkType.trim().isNotEmpty && networkType != 'Unknown') ||
      (ipv4Ip.trim().isNotEmpty && ipv4Ip != '0.0.0.0') ||
      (phoneNumber.trim().isNotEmpty && phoneNumber != 'غير متوفر');

  String get formattedDeviceType {
    final normalized = deviceType.trim().toLowerCase();
    switch (normalized) {
      case 'mifi':
      case '':
        return 'MiFi';
      case 'cpe':
        return 'CPE';
      case 'wingle':
      case 'dongle':
        return 'Dongle';
      default:
        return deviceType.trim().toUpperCase();
    }
  }

  /// تنسيق ملخص نصي جاهز للنسخ والمشاركة مع الدعم الفني.
  String buildShareableSummary() {
    final lines = <String>[
      'معلومات مودم Sam4G',
      if (modelCode.trim().isNotEmpty) 'الموديل: $modelCode',
      'IMEI: ${hasImei ? imei : 'غير متوفر'}',
      if (serialNumber.trim().isNotEmpty) 'الرقم التسلسلي (S/N): $serialNumber',
      if (imsi.trim().isNotEmpty) 'IMSI: $imsi',
      if (swVersion.trim().isNotEmpty) 'إصدار السوفتوير: $swVersion',
      if (hwVersion.trim().isNotEmpty) 'إصدار الهاردوير: $hwVersion',
      'نوع الجهاز: $formattedDeviceType',
      if (platform.trim().isNotEmpty) 'المنصة: $platform',
      if (domain.trim().isNotEmpty) 'عنوان الإدارة: $domain',
      if (networkName.trim().isNotEmpty && networkName != 'Unknown')
        'الشبكة: $networkName${networkType.trim().isNotEmpty && networkType != 'Unknown' ? ' ($networkType)' : ''}',
      if (ipv4Ip.trim().isNotEmpty && ipv4Ip != '0.0.0.0')
        'عنوان IP: $ipv4Ip',
    ];
    return lines.join('\n');
  }

  ModemInfoEntity copyWith({
    String? imei,
    String? serialNumber,
    String? modelCode,
    String? imsi,
    String? swVersion,
    String? hwVersion,
    String? deviceType,
    String? platform,
    String? domain,
    String? networkName,
    String? networkType,
    String? ipv4Ip,
    String? phoneNumber,
    int? batteryCapacity,
    bool? isCharging,
    bool? isDataConnected,
  }) {
    return ModemInfoEntity(
      imei: imei ?? this.imei,
      serialNumber: serialNumber ?? this.serialNumber,
      modelCode: modelCode ?? this.modelCode,
      imsi: imsi ?? this.imsi,
      swVersion: swVersion ?? this.swVersion,
      hwVersion: hwVersion ?? this.hwVersion,
      deviceType: deviceType ?? this.deviceType,
      platform: platform ?? this.platform,
      domain: domain ?? this.domain,
      networkName: networkName ?? this.networkName,
      networkType: networkType ?? this.networkType,
      ipv4Ip: ipv4Ip ?? this.ipv4Ip,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      batteryCapacity: batteryCapacity ?? this.batteryCapacity,
      isCharging: isCharging ?? this.isCharging,
      isDataConnected: isDataConnected ?? this.isDataConnected,
    );
  }
}
