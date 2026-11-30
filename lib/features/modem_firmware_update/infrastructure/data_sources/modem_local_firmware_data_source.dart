import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../../../core/network/session_manager.dart';
import '../../../../core/utils/constants.dart';
import '../../../dashboard/presentation/controllers/dashboard_controller.dart';
import '../../../modem_auth/presentation/controllers/auth_controller.dart';
import '../../domain/entities/modem_firmware_update_entity.dart';

class ModemLocalFirmwareDataSource {
  static const int _defaultSegmentSizeBytes = 256 * 1024; // 256 KB adaptive baseline (safe under lighttpd 60s timeout)

  final http.Client rawClient;
  final bool _useDirectUploadClient;
  final HttpClient Function()? directHttpClientFactory;
  final String baseUrl;
  final Future<String> Function({bool forceRenew})? sessionIdProvider;
  final int segmentSizeBytes;
  final bool enablePacketPacing;

  ModemLocalFirmwareDataSource({
    http.Client? rawClient,
    this.directHttpClientFactory,
    this.baseUrl = AppConstants.modemBaseUrl,
    this.sessionIdProvider,
    this.segmentSizeBytes = _defaultSegmentSizeBytes,
    this.enablePacketPacing = true,
  })  : _useDirectUploadClient =
            directHttpClientFactory != null || rawClient == null,
        rawClient = rawClient ?? _createNoKeepAliveHttpClient();

  static http.Client _createNoKeepAliveHttpClient() {
    final ioClient = HttpClient()
      ..idleTimeout = Duration.zero
      ..connectionTimeout = const Duration(seconds: 15);
    return IOClient(ioClient);
  }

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

  /// قراءة إصدار السوفتوير والهاردوير والطراز وحالة البطارية من المودم
  Future<ModemDeviceIdentity> getModemIdentity() async {
    final sessionId = await _requireSessionId();
    final ts = DateTime.now().millisecondsSinceEpoch;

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

    int batteryCapacity = -1;
    bool isCharging = false;

    final dashData = Get.isRegistered<DashboardController>()
        ? Get.find<DashboardController>().dashboardData.value
        : null;
    if (dashData != null && dashData.batteryCapacity > 0) {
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
        batteryCapacity = (batJson['capacity'] as num?)?.toInt() ?? -1;
        isCharging = batJson['status'] == 1 || batJson['status'] == '1';
      } catch (_) {}
    }

    final swVer = (versionJson['sw_ver'] ?? '').toString().trim();
    final hwVer = (versionJson['hw_ver'] ?? '').toString().trim();
    final sn = (deviceJson['sn'] ?? '').toString().trim();
    final imei = ModemDeviceIdentity.normalizeImei(
      (deviceJson['IMEI'] ?? deviceJson['imei'])?.toString(),
    );
    final deviceType = (deviceJson['device_type'] ?? 'mifi').toString().trim();
    final platform = (deviceJson['platform'] ?? '').toString().trim();

    if (swVer.isEmpty) {
      throw Exception('تعذر قراءة إصدار النظام الحالي للمودم.');
    }

    return ModemDeviceIdentity(
      swVersion: swVer,
      hwVersion: hwVer,
      serialNumber: sn,
      imei: imei,
      modelCode: resolveModelCodeFromSn(sn),
      deviceType: deviceType,
      platform: platform,
      batteryCapacity: batteryCapacity,
      isCharging: isCharging,
    );
  }

  /// قراءة حديثة ومباشرة للبطارية من المودم قبل لحظة التثبيت الفعلية
  Future<ModemDeviceIdentity> refreshBatteryStrict(
    ModemDeviceIdentity current,
  ) async {
    if (!current.requiresBatteryCheck) return current;

    final sessionId = await _requireSessionId();
    final ts = DateTime.now().millisecondsSinceEpoch;
    try {
      final batResp = await rawClient
          .get(
            Uri.parse('$baseUrl/api.cgi?path=aoc&method=get_bat_info&timeout=8&_=$ts'),
            headers: _jsonHeaders(sessionId),
          )
          .timeout(const Duration(seconds: 10));

      _throwIfSessionExpired(batResp.statusCode, batResp.body);
      final batJson = jsonDecode(batResp.body) as Map<String, dynamic>;
      final cap = (batJson['capacity'] as num?)?.toInt();
      final charging = batJson['status'] == 1 || batJson['status'] == '1';
      if (cap == null || cap < 0) {
        throw Exception('تعذر قراءة نسبة بطارية المودم بدقة قبل التحديث.');
      }
      return current.copyWith(batteryCapacity: cap, isCharging: charging);
    } catch (e) {
      if (e.toString().contains('SESSION_EXPIRED')) rethrow;
      if (current.batteryCapacity >= 0) {
        return current;
      }
      throw Exception('تعذر التحقق من مستوى بطارية المودم، تأكد من اتصالك بالمودم وحاول مجدداً.');
    }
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

  Future<InternetAddress?> _resolveDirectAddress(Uri uri) async {
    final parsed = InternetAddress.tryParse(uri.host);
    if (parsed != null) return parsed;
    try {
      final list = await InternetAddress.lookup(uri.host)
          .timeout(const Duration(seconds: 3));
      for (final addr in list) {
        if (addr.type == InternetAddressType.IPv4) return addr;
      }
      if (list.isNotEmpty) return list.first;
    } catch (_) {}
    if (uri.host.toLowerCase() == 'mobile.router') {
      return InternetAddress('192.168.8.1');
    }
    return null;
  }

  _UploadChunkProfile _selectProfileForAttempt({
    required int attempt,
    required bool preferResilientWifi,
  }) {
    final effectiveAttempt = preferResilientWifi ? attempt + 1 : attempt;
    if (effectiveAttempt <= 1) {
      return _UploadChunkProfile(
        chunkSizeBytes: segmentSizeBytes,
        sliceSizeBytes: 16 * 1024,
        sliceDelayMs: 0,
        socketSendBufferBytes: null,
        responseTimeout: const Duration(seconds: 45),
      );
    }
    if (effectiveAttempt == 2) {
      return _UploadChunkProfile(
        chunkSizeBytes:
            segmentSizeBytes > 64 * 1024 ? 64 * 1024 : segmentSizeBytes,
        sliceSizeBytes: 512,
        sliceDelayMs: enablePacketPacing ? 8 : 0,
        socketSendBufferBytes: 8192,
        responseTimeout: const Duration(seconds: 40),
      );
    }
    if (effectiveAttempt == 3) {
      return _UploadChunkProfile(
        chunkSizeBytes:
            segmentSizeBytes > 32 * 1024 ? 32 * 1024 : segmentSizeBytes,
        sliceSizeBytes: 384,
        sliceDelayMs: enablePacketPacing ? 12 : 0,
        socketSendBufferBytes: 8192,
        responseTimeout: const Duration(seconds: 35),
      );
    }
    return _UploadChunkProfile(
      chunkSizeBytes:
          segmentSizeBytes > 32 * 1024 ? 32 * 1024 : segmentSizeBytes,
      sliceSizeBytes: 256,
      sliceDelayMs: enablePacketPacing ? 15 : 0,
      socketSendBufferBytes: 4096,
      responseTimeout: const Duration(seconds: 35),
    );
  }

  /// رفع ملف .bin للمودم على شكل أجزاء متكيفة، مع تقليص حجم الشريحة وإبطاء التدفق
  /// عند ضعف الواي فاي لتجنب فقدان حزم TCP الكبيرة (1448B) وتكدس tx_queue.
  Future<void> uploadFirmwareFile(
    File binFile, {
    required void Function(double progress) onProgress,
    bool preferResilientWifi = false,
    int? solSocket,
    int? soSndbuf,
  }) async {
    String sessionId = await _requireSessionId(forceRenew: true);
    final totalSize = await binFile.length();
    if (totalSize <= 0) {
      throw Exception('ملف التحديث غير صالح أو فارغ.');
    }

    final uploadUri = Uri.parse('$baseUrl/file.cgi?Action=Upload&file=upgrade');
    InternetAddress? resolvedAddress = _useDirectUploadClient
        ? await _resolveDirectAddress(uploadUri)
        : null;
    final raf = await binFile.open(mode: FileMode.read);
    const int maxUploadAttempts = 5;

    try {
      for (int uploadAttempt = 1; uploadAttempt <= maxUploadAttempts; uploadAttempt++) {
        final profile = _selectProfileForAttempt(
          attempt: uploadAttempt,
          preferResilientWifi: preferResilientWifi,
        );

        int offset = 0;
        int chunkIndex = 0;
        await raf.setPosition(0);

        if (kDebugMode) {
          debugPrint(
            '🚀 [ModemUpload] Attempt $uploadAttempt/$maxUploadAttempts '
            '(chunk=${profile.chunkSizeBytes ~/ 1024}KB slice=${profile.sliceSizeBytes}B '
            'delay=${profile.sliceDelayMs}ms sndbuf=${profile.socketSendBufferBytes ?? "default"} '
            'resilient=$preferResilientWifi)',
          );
        }

        try {
          while (offset < totalSize) {
            final remaining = totalSize - offset;
            final currentChunkSize = remaining > profile.chunkSizeBytes
                ? profile.chunkSizeBytes
                : remaining;
            final chunkBytes = await raf.read(currentChunkSize);
            final bool isFinalChunk = offset + currentChunkSize >= totalSize;

            // مهم جداً: الجزء الأول يرسل الحجم الكلي في Content-Type كما في ajax_calls.js
            final contentTypeHeader = offset == 0
                ? 'application/octet-stream, $totalSize'
                : 'application/octet-stream';

            final chunkStartOffset = offset;
            final result = _useDirectUploadClient
                ? await _uploadChunkDirectSocket(
                    uri: uploadUri,
                    resolvedAddress: resolvedAddress,
                    chunkIndex: chunkIndex,
                    isFinalChunk: isFinalChunk,
                    profile: profile,
                    solSocket: solSocket,
                    soSndbuf: soSndbuf,
                    sessionId: sessionId,
                    contentTypeHeader: contentTypeHeader,
                    chunkBytes: chunkBytes,
                    onChunkWriteProgress: (sentBytes) {
                      // تقدم متزن أثناء الإرسال ثم يُثبت بالكامل بعد تأكيد 200 OK من المودم
                      final liveBytes = chunkStartOffset + (sentBytes * 0.50);
                      onProgress((liveBytes / totalSize).clamp(0.0, 0.99));
                    },
                  )
                : await _uploadChunkViaClient(
                    uri: uploadUri,
                    sessionId: sessionId,
                    contentTypeHeader: contentTypeHeader,
                    chunkBytes: chunkBytes,
                  );

            if (result.statusCode == 401 || _containsSessionExpired(result.body)) {
              if (offset == 0 && uploadAttempt < maxUploadAttempts) {
                sessionId = await _requireSessionId(forceRenew: true);
                break;
              }
              throw Exception('انتهت جلسة المودم أثناء رفع التحديث. يرجى إعادة المحاولة.');
            }

            if (result.statusCode != 200) {
              throw Exception('رفض المودم استقبال جزء التحديث (${result.statusCode}).');
            }

            offset += chunkBytes.length;
            chunkIndex++;
            onProgress((offset / totalSize).clamp(0.0, 1.0));

            if (offset < totalSize) {
              await Future.delayed(const Duration(milliseconds: 60));
            }
          }

          if (offset >= totalSize) {
            return;
          }
        } catch (e) {
          final isRetryableNetwork = _isRetryableUploadError(e);
          debugPrint(
            '⚠️ [ModemUpload] Attempt $uploadAttempt/$maxUploadAttempts '
            '(chunk=${profile.chunkSizeBytes ~/ 1024}KB) failed at offset $offset: $e',
          );

          if (!isRetryableNetwork || uploadAttempt >= maxUploadAttempts) {
            if (isRetryableNetwork) {
              throw Exception(
                'انقطع الاتصال بالمودم أثناء رفع التحديث. أوقف نقطة الاتصال المحمولة إن كانت مفعّلة، اقترب من المودم وأعد المحاولة.',
              );
            }
            rethrow;
          }

          await clearFailedState();
          await Future.delayed(Duration(milliseconds: offset == 0 ? 1200 : 1800));
          if (_useDirectUploadClient) {
            resolvedAddress ??= await _resolveDirectAddress(uploadUri);
          }
          try {
            sessionId = await _requireSessionId(forceRenew: true);
          } catch (_) {}
          onProgress(0.0);
        }
      }
    } finally {
      await raf.close();
    }
  }

  Future<({int statusCode, String body})> _uploadChunkViaClient({
    required Uri uri,
    required String sessionId,
    required String contentTypeHeader,
    required List<int> chunkBytes,
  }) async {
    final origin = '${uri.scheme}://${uri.authority}';
    final response = await rawClient
        .post(
          uri,
          headers: {
            'Cookie': 'CGISID=$sessionId',
            'Content-Type': contentTypeHeader,
            'Connection': 'close',
            'X-Requested-With': 'XMLHttpRequest',
            'Origin': origin,
            'Referer': '$origin/html/firmware.html',
            'Accept': 'application/xml, text/xml, */*; q=0.01',
          },
          body: chunkBytes,
        )
        .timeout(const Duration(seconds: 120));
    return (statusCode: response.statusCode, body: response.body);
  }

  Future<({int statusCode, String body})> _uploadChunkDirectSocket({
    required Uri uri,
    required InternetAddress? resolvedAddress,
    required int chunkIndex,
    required bool isFinalChunk,
    required _UploadChunkProfile profile,
    required int? solSocket,
    required int? soSndbuf,
    required String sessionId,
    required String contentTypeHeader,
    required List<int> chunkBytes,
    required void Function(int sentBytes) onChunkWriteProgress,
  }) async {
    final totalSw = Stopwatch()..start();
    final ioClient = directHttpClientFactory != null
        ? directHttpClientFactory!()
        : (HttpClient()
          ..idleTimeout = Duration.zero
          ..connectionTimeout = const Duration(seconds: 20));
    if (directHttpClientFactory == null && resolvedAddress != null) {
      ioClient.connectionFactory = (Uri targetUrl, String? proxyHost, int? proxyPort) async {
        final task = await Socket.startConnect(resolvedAddress, targetUrl.port);
        return ConnectionTask.fromSocket(
          task.socket.then((socket) {
            try {
              socket.setOption(SocketOption.tcpNoDelay, true);
            } catch (_) {}
            if (profile.socketSendBufferBytes != null &&
                solSocket != null &&
                soSndbuf != null) {
              try {
                final optBytes = ByteData(4)
                  ..setInt32(0, profile.socketSendBufferBytes!, Endian.host);
                socket.setRawOption(
                  RawSocketOption(
                    solSocket,
                    soSndbuf,
                    optBytes.buffer.asUint8List(),
                  ),
                );
              } catch (_) {}
            }
            return socket;
          }),
          task.cancel,
        );
      };
    }

    int openMs = 0;
    int writeMs = 0;
    int respMs = 0;
    try {
      final openSw = Stopwatch()..start();
      final request = await ioClient.postUrl(uri).timeout(
        const Duration(seconds: 25),
      );
      openMs = openSw.elapsedMilliseconds;

      final origin = '${uri.scheme}://${uri.authority}';
      request.persistentConnection = false;
      request.bufferOutput = false;
      request.followRedirects = false;
      request.headers.set('Cookie', 'CGISID=$sessionId', preserveHeaderCase: true);
      request.headers.set('Content-Type', contentTypeHeader, preserveHeaderCase: true);
      request.headers.set('Connection', 'close', preserveHeaderCase: true);
      request.headers.set('X-Requested-With', 'XMLHttpRequest', preserveHeaderCase: true);
      request.headers.set('Origin', origin, preserveHeaderCase: true);
      request.headers.set('Referer', '$origin/html/firmware.html', preserveHeaderCase: true);
      request.headers.set(
        'Accept',
        'application/xml, text/xml, */*; q=0.01',
        preserveHeaderCase: true,
      );
      request.headers.removeAll('expect');
      request.contentLength = chunkBytes.length;

      final writeSw = Stopwatch()..start();
      final int sliceSize = profile.sliceSizeBytes;
      int sent = 0;
      while (sent < chunkBytes.length) {
        final int end = (sent + sliceSize > chunkBytes.length)
            ? chunkBytes.length
            : sent + sliceSize;
        request.add(chunkBytes.sublist(sent, end));
        sent = end;
        onChunkWriteProgress(sent);
        await request.flush().timeout(const Duration(seconds: 20));
        if (sent < chunkBytes.length && profile.sliceDelayMs > 0) {
          await Future.delayed(Duration(milliseconds: profile.sliceDelayMs));
        }
      }
      writeMs = writeSw.elapsedMilliseconds;

      final respSw = Stopwatch()..start();
      final response = await request.close().timeout(profile.responseTimeout);
      final bodyBytes = await response
          .fold<List<int>>([], (acc, data) => acc..addAll(data))
          .timeout(const Duration(seconds: 30));
      respMs = respSw.elapsedMilliseconds;

      final bodyText = utf8.decode(bodyBytes, allowMalformed: true);
      if (kDebugMode && (chunkIndex == 0 || chunkIndex % 8 == 0 || isFinalChunk)) {
        debugPrint(
          '📤 [ModemUpload] chunk #$chunkIndex (${chunkBytes.length}B) status=${response.statusCode} '
          'total=${totalSw.elapsedMilliseconds}ms (open=${openMs}ms write=${writeMs}ms resp=${respMs}ms)',
        );
      }
      return (
        statusCode: response.statusCode,
        body: bodyText,
      );
    } catch (e) {
      debugPrint(
        '❌ [ModemUpload] chunk #$chunkIndex (${chunkBytes.length}B) failed after ${totalSw.elapsedMilliseconds}ms '
        '(open=${openMs}ms write=${writeMs}ms): $e',
      );
      rethrow;
    } finally {
      ioClient.close(force: true);
    }
  }

  static bool _isRetryableUploadError(Object e) {
    if (e is SocketException ||
        e is HttpException ||
        e is http.ClientException ||
        e is TimeoutException) {
      return true;
    }
    final msg = e.toString().toLowerCase();
    return msg.contains('connection closed') ||
        msg.contains('connection reset') ||
        msg.contains('clientexception') ||
        msg.contains('socketexception') ||
        msg.contains('httpexception') ||
        msg.contains('broken pipe');
  }

  /// متابعة حالة تثبيت النظام على المودم عبر ota -> new_query حتى يكتمل أو يفشل
  Future<void> waitForFlashCompletion({
    Duration maxWait = const Duration(seconds: 180),
  }) async {
    final sessionId = await _requireSessionId();
    final deadline = DateTime.now().add(maxWait);
    bool sawUpdatingLocal = false;
    int consecutiveDisconnectsAfterUpdating = 0;

    while (DateTime.now().isBefore(deadline)) {
      final ts = DateTime.now().millisecondsSinceEpoch;
      try {
        final response = await rawClient
            .post(
              Uri.parse('$baseUrl/api.cgi?path=ota&method=new_query&timeout=20&_=$ts'),
              headers: _jsonHeaders(sessionId),
              body: jsonEncode({'type': '1'}),
            )
            .timeout(const Duration(seconds: 12));

        if (response.statusCode == 200) {
          consecutiveDisconnectsAfterUpdating = 0;
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final state = (data['response'] ?? '').toString().trim().toLowerCase();

          if (state == 'success') {
            return;
          }
          if (state == 'updating,local' || state == 'checking') {
            sawUpdatingLocal = true;
          }
          if (state == 'failed') {
            await clearFailedState();
            throw Exception('فشل المودم في التحقق من ملف التحديث أو تثبيته.');
          }
        }
      } catch (e) {
        if (e.toString().contains('فشل المودم')) rethrow;
        // إذا كان المودم بدأ التثبيت فعلياً وانقطع الاتصال عدة مرات متتالية بسبب بدء إعادة التشغيل التلقائي
        if (sawUpdatingLocal) {
          consecutiveDisconnectsAfterUpdating++;
          if (consecutiveDisconnectsAfterUpdating >= 6) {
            return;
          }
        }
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
    } catch (_) {}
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

class _UploadChunkProfile {
  final int chunkSizeBytes;
  final int sliceSizeBytes;
  final int sliceDelayMs;
  final int? socketSendBufferBytes;
  final Duration responseTimeout;

  const _UploadChunkProfile({
    required this.chunkSizeBytes,
    required this.sliceSizeBytes,
    required this.sliceDelayMs,
    required this.socketSendBufferBytes,
    required this.responseTimeout,
  });
}
