import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../../../../core/network/session_manager.dart';
import '../../../../core/utils/constants.dart';
import '../../../dashboard/presentation/controllers/dashboard_controller.dart';
import '../../../modem_auth/presentation/controllers/auth_controller.dart';
import '../../domain/entities/modem_firmware_update_entity.dart';

class ModemLocalFirmwareDataSource {
  static const int _segmentSizeBytes = 1024 * 1024; // 1 MB per chunk (from router firmware.html)

  final http.Client rawClient;
  final String baseUrl;
  final Future<String> Function({bool forceRenew})? sessionIdProvider;

  ModemLocalFirmwareDataSource({
    http.Client? rawClient,
    this.baseUrl = AppConstants.modemBaseUrl,
    this.sessionIdProvider,
  }) : rawClient = rawClient ?? http.Client();

  Future<String> _requireSessionId({bool forceRenew = false}) async {
    if (sessionIdProvider != null) {
      return sessionIdProvider!(forceRenew: forceRenew);
    }
    String? sn;
    if (Get.isRegistered<AuthController>()) {
      final auth = Get.find<AuthController>();
      sn = auth.currentSN.value;
      if (forceRenew) {
        final renewed = await auth.renewSession();
        if (renewed && auth.currentUser?.sessionId != null) {
          return auth.currentUser!.sessionId!;
        }
      }
      final active = auth.currentUser?.sessionId;
      if (active != null && active.isNotEmpty) {
        return active;
      }
    }

    final saved = await SessionManager.getSessionId(sn);
    if (saved != null && saved.isNotEmpty) {
      return saved;
    }
    throw Exception('SESSION_EXPIRED');
  }

  Map<String, String> _jsonHeaders(String sessionId) => {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/javascript, */*; q=0.01',
        'X-Requested-With': 'XMLHttpRequest',
        'Cookie': 'CGISID=$sessionId',
      };

  /// قراءة إصدار السوفتوير والهاردوير والطراز وحالة البطارية مباشرة من المودم
  Future<ModemDeviceIdentity> getModemIdentity() async {
    final sessionId = await _requireSessionId();
    final ts = DateTime.now().millisecondsSinceEpoch;

    // استخدام مهلة كافية (15 ثانية) لأن المودم قد يكون مشغولاً بطلبات الواجهة عند بدء التشغيل
    final versionFuture = rawClient
        .get(
          Uri.parse('$baseUrl/api.cgi?path=version&method=get_ww_version&timeout=20&_=$ts'),
          headers: _jsonHeaders(sessionId),
        )
        .timeout(const Duration(seconds: 15));

    final deviceInfoFuture = rawClient
        .get(
          Uri.parse('$baseUrl/api.cgi?path=router&method=get_device_info&timeout=20&_=$ts'),
          headers: _jsonHeaders(sessionId),
        )
        .timeout(const Duration(seconds: 15));

    final coreResponses = await Future.wait([versionFuture, deviceInfoFuture]);

    final versionBody = coreResponses[0].body;
    _throwIfSessionExpired(coreResponses[0].statusCode, versionBody);
    final versionJson = jsonDecode(versionBody) as Map<String, dynamic>;

    final deviceBody = coreResponses[1].body;
    _throwIfSessionExpired(coreResponses[1].statusCode, deviceBody);
    final deviceJson = jsonDecode(deviceBody) as Map<String, dynamic>;

    int batteryCapacity = 100;
    bool isCharging = false;

    final dashData = Get.isRegistered<DashboardController>()
        ? Get.find<DashboardController>().dashboardData.value
        : null;
    if (dashData != null) {
      batteryCapacity = dashData.batteryCapacity;
      isCharging = dashData.isCharging;
    } else {
      try {
        final batResp = await rawClient
            .get(
              Uri.parse('$baseUrl/api.cgi?path=aoc&method=get_bat_info&timeout=5&_=$ts'),
              headers: _jsonHeaders(sessionId),
            )
            .timeout(const Duration(seconds: 6));
        final batJson = jsonDecode(batResp.body) as Map<String, dynamic>;
        batteryCapacity = (batJson['capacity'] as num?)?.toInt() ?? 100;
        isCharging = batJson['status'] == 1 || batJson['status'] == '1';
      } catch (_) {}
    }

    final swVer = (versionJson['sw_ver'] ?? '').toString().trim();
    final hwVer = (versionJson['hw_ver'] ?? '').toString().trim();
    final sn = (deviceJson['sn'] ?? '').toString().trim();
    final deviceType = (deviceJson['device_type'] ?? 'mifi').toString().trim();
    final platform = (deviceJson['platform'] ?? '').toString().trim();

    if (swVer.isEmpty) {
      throw Exception('تعذر قراءة إصدار النظام الحالي للمودم.');
    }

    return ModemDeviceIdentity(
      swVersion: swVer,
      hwVersion: hwVer,
      serialNumber: sn,
      modelCode: resolveModelCodeFromSn(sn),
      deviceType: deviceType,
      platform: platform,
      batteryCapacity: batteryCapacity,
      isCharging: isCharging,
    );
  }

  static String resolveModelCodeFromSn(String sn) {
    var cleanSn = sn.trim();
    if (cleanSn.isEmpty) return '';
    if (cleanSn.toUpperCase().startsWith('SAM4G')) {
      cleanSn = cleanSn.substring(5).trim();
      if (cleanSn.startsWith('-') || cleanSn.startsWith('_')) {
        cleanSn = cleanSn.substring(1).trim();
      }
    }
    return cleanSn.length >= 3
        ? cleanSn.substring(0, 3).toUpperCase()
        : cleanSn.toUpperCase();
  }

  /// رفع ملف .bin للمودم على شكل أجزاء بحجم 1MB كما تفعل صفحة firmware.html الرسمية
  Future<void> uploadFirmwareFile(
    File binFile, {
    required void Function(double progress) onProgress,
  }) async {
    String sessionId = await _requireSessionId();
    final totalSize = await binFile.length();
    if (totalSize <= 0) {
      throw Exception('ملف التحديث غير صالح أو فارغ.');
    }

    final raf = await binFile.open(mode: FileMode.read);
    int offset = 0;

    try {
      while (offset < totalSize) {
        final remaining = totalSize - offset;
        final currentChunkSize = remaining > _segmentSizeBytes ? _segmentSizeBytes : remaining;
        final chunkBytes = await raf.read(currentChunkSize);

        // مهم جداً: الجزء الأول يجب أن يرسل الحجم الكلي في Content-Type كما في ajax_calls.js
        final contentTypeHeader = offset == 0
            ? 'application/octet-stream, $totalSize'
            : 'application/octet-stream';

        final response = await rawClient
            .post(
              Uri.parse('$baseUrl/file.cgi?Action=Upload&file=upgrade'),
              headers: {
                'Cookie': 'CGISID=$sessionId',
                'Content-Type': contentTypeHeader,
              },
              body: chunkBytes,
            )
            .timeout(const Duration(seconds: 60));

        if (response.statusCode == 401 || _containsSessionExpired(response.body)) {
          if (offset == 0) {
            sessionId = await _requireSessionId(forceRenew: true);
            await raf.setPosition(0);
            continue;
          }
          throw Exception('انتهت جلسة المودم أثناء رفع التحديث. يرجى إعادة المحاولة.');
        }

        if (response.statusCode != 200) {
          throw Exception('رفض المودم استقبال جزء التحديث (${response.statusCode}).');
        }

        offset += chunkBytes.length;
        onProgress((offset / totalSize).clamp(0.0, 1.0));

        // فترة راحة قصيرة مطابقة لـ setTimeout(..., 250) في واجهة المودم
        if (offset < totalSize) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
    } finally {
      await raf.close();
    }
  }

  /// متابعة حالة تثبيت النظام على المودم عبر ota -> new_query حتى يكتمل أو يفشل
  Future<void> waitForFlashCompletion({
    Duration maxWait = const Duration(seconds: 120),
  }) async {
    final sessionId = await _requireSessionId();
    final deadline = DateTime.now().add(maxWait);

    while (DateTime.now().isBefore(deadline)) {
      final ts = DateTime.now().millisecondsSinceEpoch;
      try {
        final response = await rawClient
            .post(
              Uri.parse('$baseUrl/api.cgi?path=ota&method=new_query&timeout=20&_=$ts'),
              headers: _jsonHeaders(sessionId),
              body: jsonEncode({'type': '1'}),
            )
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final state = (data['response'] ?? '').toString().trim().toLowerCase();

          if (state == 'success') {
            return;
          }
          if (state == 'failed') {
            await clearFailedState();
            throw Exception('فشل المودم في التحقق من ملف التحديث أو تثبيته.');
          }
          // في حال 'updating,local' أو 'checking' نواصل الانتظار
        }
      } catch (e) {
        if (e.toString().contains('فشل المودم')) rethrow;
      }

      await Future.delayed(const Duration(seconds: 1));
    }

    throw Exception('انتهى وقت انتظار تأكيد التثبيت من المودم.');
  }

  Future<void> clearFailedState() async {
    try {
      final sessionId = await _requireSessionId();
      final ts = DateTime.now().millisecondsSinceEpoch;
      await rawClient
          .post(
            Uri.parse('$baseUrl/api.cgi?path=ota&method=clear_failed_state&timeout=20&_=$ts'),
            headers: _jsonHeaders(sessionId),
            body: jsonEncode({}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<void> rebootModem() async {
    try {
      final sessionId = await _requireSessionId();
      final ts = DateTime.now().millisecondsSinceEpoch;
      await rawClient
          .get(
            Uri.parse('$baseUrl/api.cgi?path=router&method=router_call_reboot&timeout=20&_=$ts'),
            headers: {
              ..._jsonHeaders(sessionId),
              'reset_time': '1',
            },
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // المودم قد يقطع الاتصال فوراً عند بدء إعادة التشغيل
    }
  }

  void _throwIfSessionExpired(int statusCode, String body) {
    if (statusCode == 401 || _containsSessionExpired(body)) {
      throw Exception('SESSION_EXPIRED');
    }
  }

  bool _containsSessionExpired(String body) {
    final normalized = body.toLowerCase().replaceAll(' ', '');
    return normalized.contains('sessionnoexist') ||
        normalized.contains('sessionfail') ||
        normalized.contains('authorizationisnotok') ||
        normalized.contains('login.html');
  }
}
