import 'package:linkary/features/modem_firmware_update/domain/entities/modem_firmware_update_entity.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_local_firmware_data_source.dart';

import '../../domain/entities/modem_info_entity.dart';

/// نموذج لتحويل استجابات `get_device_info` و `get_ww_version` إلى [ModemInfoEntity].
class ModemInfoModel extends ModemInfoEntity {
  const ModemInfoModel({
    required super.imei,
    required super.serialNumber,
    required super.modelCode,
    required super.imsi,
    required super.swVersion,
    required super.hwVersion,
    required super.deviceType,
    required super.platform,
    required super.domain,
    super.networkName,
    super.networkType,
    super.ipv4Ip,
    super.phoneNumber,
    super.batteryCapacity,
    super.isCharging,
    super.isDataConnected,
  });

  static String _cleanField(Object? raw) {
    final text = (raw ?? '').toString().trim();
    final lower = text.toLowerCase();
    if (text.isEmpty ||
        lower == 'null' ||
        lower == 'n/a' ||
        lower == 'unknown' ||
        text == '--') {
      return '';
    }
    return text;
  }

  factory ModemInfoModel.fromApiResponses({
    required Map<String, dynamic> deviceJson,
    required Map<String, dynamic> versionJson,
    String fallbackImei = '',
    String networkName = '',
    String networkType = '',
    String ipv4Ip = '',
    String phoneNumber = '',
    int batteryCapacity = -1,
    bool isCharging = false,
    bool isDataConnected = false,
  }) {
    final sn = _cleanField(deviceJson['sn']);
    final rawImei = _cleanField(
      deviceJson['IMEI'] ?? deviceJson['imei'] ?? fallbackImei,
    );
    final normalizedImei = ModemDeviceIdentity.normalizeImei(rawImei);
    final imei = normalizedImei.isNotEmpty
        ? normalizedImei
        : ModemDeviceIdentity.normalizeImei(fallbackImei);

    final domain = _cleanField(deviceJson['domain']);

    return ModemInfoModel(
      imei: imei,
      serialNumber: sn,
      modelCode: ModemLocalFirmwareDataSource.resolveModelCodeFromSn(sn),
      imsi: _cleanField(deviceJson['IMSI'] ?? deviceJson['imsi']),
      swVersion: _cleanField(versionJson['sw_ver'] ?? versionJson['fw_ver']),
      hwVersion: _cleanField(versionJson['hw_ver']),
      deviceType: _cleanField(deviceJson['device_type']).isNotEmpty
          ? _cleanField(deviceJson['device_type'])
          : 'mifi',
      platform: _cleanField(deviceJson['platform']),
      domain: domain.isNotEmpty ? domain : 'mobile.router',
      networkName: _cleanField(networkName),
      networkType: _cleanField(networkType),
      ipv4Ip: _cleanField(ipv4Ip),
      phoneNumber: _cleanField(phoneNumber),
      batteryCapacity: batteryCapacity,
      isCharging: isCharging,
      isDataConnected: isDataConnected,
    );
  }
}
