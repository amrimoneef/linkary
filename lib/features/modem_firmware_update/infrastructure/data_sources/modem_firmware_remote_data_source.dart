import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../domain/entities/modem_firmware_update_entity.dart';
import '../models/modem_firmware_update_model.dart';
import 'modem_firmware_cache_storage.dart';

class _EndpointProbeResult {
  final bool succeeded;
  final ModemFirmwareUpdateModel? update;
  final Object? error;

  const _EndpointProbeResult.success(this.update)
      : succeeded = true,
        error = null;

  const _EndpointProbeResult.failure(this.error)
      : succeeded = false,
        update = null;
}

enum FirmwareReportDeliveryStatus {
  delivered,
  dropPermanent,
  retryLater,
}

class ModemFirmwareRemoteDataSource {
  static const String productionCheckEndpoint =
      'https://sam4g.com/api/agent/modem-firmware/check';
  static const String stagingCheckEndpoint =
      'https://test.sam4g.com/api/agent/modem-firmware/check';
  static const String reportPath = '/api/agent/modem-firmware/report';

  static const String appPackageId = 'com.sam4g.app_settings';
  static const String userAgentValue = 'Settings-App/1.0.4';
  static const String _signatureSalt = 'linkary_mobile_firmware_secure_salt_2026';

  static final Random _random = Random.secure();

  final http.Client client;
  final List<String> checkEndpoints;
  bool _cancelRequested = false;

  ModemFirmwareRemoteDataSource({
    http.Client? client,
    List<String>? checkEndpoints,
  })  : client = client ?? http.Client(),
        checkEndpoints = checkEndpoints ?? defaultEndpointsForBuild();

  /// في وضع التطوير تُعطى الأولوية لخادم الاختبار test.sam4g.com ثم الإنتاج sam4g.com،
  /// وفي وضع الإصدار تُعطى الأولوية للإنتاج sam4g.com ثم الاحتياط/الاختبار test.sam4g.com.
  static List<String> defaultEndpointsForBuild({bool isDebug = kDebugMode}) {
    return isDebug
        ? const [stagingCheckEndpoint, productionCheckEndpoint]
        : const [productionCheckEndpoint, stagingCheckEndpoint];
  }

  /// توليد ترويسات الحماية والتوقيع الرقمي HMAC-SHA256 لكل طلب
  static Map<String, String> buildSignedHeaders(
    Uri uri, {
    required String accept,
    DateTime? now,
    String? customNonce,
  }) {
    final currentTime = now ?? DateTime.now();
    final timestamp = currentTime.millisecondsSinceEpoch ~/ 1000;
    final nonceSuffix = _random.nextInt(999999).toString().padLeft(6, '0');
    final nonce = customNonce ?? '${currentTime.microsecondsSinceEpoch}_$nonceSuffix';

    final hmac = Hmac(sha256, utf8.encode(_signatureSalt));
    final signaturePayload = '$timestamp:$nonce:${uri.path}';
    final signature = hmac.convert(utf8.encode(signaturePayload)).toString();

    return {
      'User-Agent': userAgentValue,
      'X-Timestamp': timestamp.toString(),
      'X-Request-Nonce': nonce,
      'X-App-Signature': signature,
      'X-App-Package': appPackageId,
      'Accept': accept,
    };
  }

  void requestCancelDownload() {
    _cancelRequested = true;
  }

  /// فحص التحديثات بالتوازي عبر الخادمين (sam4g.com و test.sam4g.com) مع الحفاظ على الأولوية
  /// وتجاهل أخطاء الخادم غير المتاح طالما استجاب الخادم الآخر بنجاح.
  Future<ModemFirmwareUpdateModel?> checkForUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  }) async {
    final cleanImei = ModemDeviceIdentity.normalizeImei(modemIdentity.imei);
    final queryParams = <String, String>{
      'android_version': androidVersion,
      if (androidSdk > 0) 'android_sdk': androidSdk.toString(),
      'modem_version': modemIdentity.swVersion,
      if (modemIdentity.hwVersion.isNotEmpty) 'modem_hw_version': modemIdentity.hwVersion,
      if (modemIdentity.modelCode.isNotEmpty) 'modem_model': modemIdentity.modelCode,
      if (modemIdentity.serialNumber.isNotEmpty) 'modem_sn': modemIdentity.serialNumber,
      if (cleanImei.isNotEmpty) 'modem_imei': cleanImei,
      if (appVersion.isNotEmpty) 'app_version': appVersion,
    };

    final probes = await Future.wait(
      checkEndpoints.map(
        (endpoint) => _probeSingleEndpoint(
          endpoint: endpoint,
          queryParams: queryParams,
          modemIdentity: modemIdentity,
        ),
      ),
    );

    bool anySucceeded = false;
    Object? firstError;

    for (final probe in probes) {
      if (probe.succeeded) {
        anySucceeded = true;
        if (probe.update != null) {
          return probe.update;
        }
      } else {
        firstError ??= probe.error;
      }
    }

    if (!anySucceeded && firstError != null) {
      throw Exception(firstError.toString().replaceFirst('Exception: ', ''));
    }

    return null;
  }

  Future<_EndpointProbeResult> _probeSingleEndpoint({
    required String endpoint,
    required Map<String, String> queryParams,
    required ModemDeviceIdentity modemIdentity,
  }) async {
    try {
      final baseUri = Uri.parse(endpoint);
      final uri = baseUri.replace(queryParameters: queryParams);

      var response = await client
          .get(
            uri,
            headers: buildSignedHeaders(uri, accept: 'application/json'),
          )
          .timeout(const Duration(seconds: 8));

      // إذا كانت ساعة الجهاز متقدمة/متأخرة عن ساعة السيرفر بأكثر من 5 دقائق،
      // نعيد التوقيع تلقائياً باستخدام ترويسة Date القادمة من السيرفر لمرة واحدة.
      if (response.statusCode == 401) {
        final wwwAuth = response.headers['www-authenticate'] ?? '';
        if (wwwAuth.toLowerCase().contains('basic')) {
          return _EndpointProbeResult.failure(
            Exception('الخادم (${baseUri.host}) محمي بمصادقة Nginx Basic Auth.'),
          );
        }
        final serverNow = _parseServerDateHeader(response.headers['date']);
        if (serverNow != null) {
          response = await client
              .get(
                uri,
                headers: buildSignedHeaders(
                  uri,
                  accept: 'application/json',
                  now: serverNow,
                ),
              )
              .timeout(const Duration(seconds: 8));
        }
      }

      if (response.statusCode == 401) {
        return _EndpointProbeResult.failure(
          Exception('فشل التحقق الأمني من التوقيع الرقمي (${baseUri.host}).'),
        );
      }

      if (response.statusCode == 429) {
        return _EndpointProbeResult.failure(
          Exception('تم تجاوز الحد المسموح للطلبات، يرجى المحاولة بعد قليل.'),
        );
      }

      if (response.statusCode != 200) {
        return _EndpointProbeResult.failure(
          Exception('فشل التحقق من ${baseUri.host} (${response.statusCode})'),
        );
      }

      final body = utf8.decode(response.bodyBytes).trim();
      if (body.isEmpty || body.startsWith('<')) {
        return _EndpointProbeResult.failure(
          Exception('لا يوجد اتصال فعلي بالإنترنت (${baseUri.host}).'),
        );
      }

      final decoded = jsonDecode(body) as Map<String, dynamic>;
      if (decoded['success'] != true ||
          decoded['update_available'] != true ||
          decoded['data'] == null) {
        return const _EndpointProbeResult.success(null);
      }

      final data = decoded['data'] as Map<String, dynamic>;
      final model = ModemFirmwareUpdateModel.fromJson(
        data,
        fallbackCurrentVersion: modemIdentity.swVersion,
        sourceOrigin: baseUri.origin,
        sourceHost: baseUri.host,
      );

      if (model.downloadUrl.isEmpty || model.targetModemVersion.isEmpty) {
        return const _EndpointProbeResult.success(null);
      }

      // حماية إضافية على مستوى التطبيق: لا تقترح التحديث إذا كان المودم على نفس الإصدار بالفعل
      if (modemIdentity.swVersion.isNotEmpty &&
          modemIdentity.swVersion.toLowerCase() ==
              model.targetModemVersion.toLowerCase()) {
        return const _EndpointProbeResult.success(null);
      }

      return _EndpointProbeResult.success(model);
    } catch (e) {
      debugPrint('ℹ️ [ModemFirmwareRemote] Endpoint $endpoint failed: $e');
      return _EndpointProbeResult.failure(e);
    }
  }

  /// تنزيل ملف .bin إلى المسار الدائم مع دعم HTTP Range 206 والاستكمال وحفظ .part
  /// وإعادة المحاولة التلقائية وحساب السرعة والتحقق من SHA-256.
  Future<File> downloadResumableToPath({
    required String downloadUrl,
    required File targetFile,
    required File partFile,
    required int expectedSize,
    required String expectedSha256,
    required void Function(int receivedBytes, int totalBytes, int speedBps) onProgress,
    int maxAttempts = 6,
  }) async {
    _cancelRequested = false;

    if (await ModemFirmwareCacheStorage.verifyFile(
      targetFile,
      expectedSize: expectedSize,
      expectedSha256: expectedSha256,
    )) {
      final sz = await targetFile.length();
      onProgress(sz, sz, 0);
      return targetFile;
    }

    await targetFile.parent.create(recursive: true);

    Duration serverClockOffset = Duration.zero;
    Object? lastError;

    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      if (_cancelRequested) {
        throw Exception('تم إلغاء التنزيل.');
      }

      int existingBytes = await partFile.exists() ? await partFile.length() : 0;
      if (expectedSize > 0 && existingBytes > expectedSize) {
        await partFile.delete();
        existingBytes = 0;
      }

      // إذا اكتمل حجم .part مسبقاً، نتحقق مباشرة دون أي اتصال
      if (expectedSize > 0 && existingBytes == expectedSize) {
        if (await ModemFirmwareCacheStorage.verifyFile(
          partFile,
          expectedSize: expectedSize,
          expectedSha256: expectedSha256,
        )) {
          if (await targetFile.exists()) await targetFile.delete();
          return await partFile.rename(targetFile.path);
        } else {
          await partFile.delete();
          existingBytes = 0;
        }
      }

      IOSink? sink;
      try {
        final uri = Uri.parse(downloadUrl);
        http.StreamedResponse streamedResponse = await _sendSignedDownloadRequest(
          uri,
          existingBytes: existingBytes,
          now: DateTime.now().add(serverClockOffset),
        );

        if (streamedResponse.statusCode == 401) {
          final wwwAuth = streamedResponse.headers['www-authenticate'] ?? '';
          if (wwwAuth.toLowerCase().contains('basic')) {
            await streamedResponse.stream.drain<void>();
            throw Exception(
              'مسار تنزيل التحديث محمي بمصادقة الخادم (Nginx Basic Auth).',
            );
          }
          final serverNow = _parseServerDateHeader(streamedResponse.headers['date']);
          await streamedResponse.stream.drain<void>();
          if (serverNow != null) {
            serverClockOffset = serverNow.difference(DateTime.now());
            streamedResponse = await _sendSignedDownloadRequest(
              uri,
              existingBytes: existingBytes,
              now: serverNow,
            );
          }
        }

        if (streamedResponse.statusCode == 416) {
          await streamedResponse.stream.drain<void>();
          if (await partFile.exists()) await partFile.delete();
          continue;
        }

        if (streamedResponse.statusCode == 401) {
          await streamedResponse.stream.drain<void>();
          throw Exception('فشل التحقق الأمني أثناء طلب ملف التحديث.');
        }

        if (streamedResponse.statusCode == 429) {
          await streamedResponse.stream.drain<void>();
          throw Exception('تم تجاوز حد تنزيل التحديثات المسموح، يرجى المحاولة لاحقاً.');
        }

        if (streamedResponse.statusCode != 200 &&
            streamedResponse.statusCode != 206) {
          await streamedResponse.stream.drain<void>();
          throw Exception(
              'تعذر تنزيل ملف التحديث من الخادم (${streamedResponse.statusCode})');
        }

        final isPartial = streamedResponse.statusCode == 206;
        final appendMode = isPartial && existingBytes > 0;
        final startOffset = appendMode ? existingBytes : 0;
        final contentLen = streamedResponse.contentLength;
        final totalBytes = expectedSize > 0
            ? expectedSize
            : (contentLen != null && contentLen > 0 ? startOffset + contentLen : 0);

        int receivedBytes = startOffset;
        int windowBytes = 0;
        final stopwatch = Stopwatch()..start();
        int lastEmitMs = 0;

        sink = partFile.openWrite(
          mode: appendMode ? FileMode.append : FileMode.write,
        );

        await for (final chunk in streamedResponse.stream.timeout(
          const Duration(seconds: 30),
        )) {
          if (_cancelRequested) {
            throw Exception('تم إلغاء التنزيل.');
          }
          sink.add(chunk);
          receivedBytes += chunk.length;
          windowBytes += chunk.length;

          final elapsedMs = stopwatch.elapsedMilliseconds;
          if (elapsedMs - lastEmitMs >= 350 ||
              (totalBytes > 0 && receivedBytes >= totalBytes)) {
            final secs = elapsedMs / 1000.0;
            final speedBps = secs > 0.1 ? (windowBytes / secs).round() : 0;
            onProgress(receivedBytes, totalBytes, speedBps);
            lastEmitMs = elapsedMs;
            if (elapsedMs >= 2000) {
              windowBytes = 0;
              stopwatch.reset();
              stopwatch.start();
              lastEmitMs = 0;
            }
          }
        }

        await sink.flush();
        await sink.close();
        sink = null;

        if (_cancelRequested) {
          throw Exception('تم إلغاء التنزيل.');
        }

        final actualLength = await partFile.length();
        if (actualLength <= 0 || (expectedSize > 0 && actualLength != expectedSize)) {
          lastError = Exception('انقطع الاتصال قبل اكتمال التنزيل، سيتم الاستئناف تلقائياً.');
          if (attempt < maxAttempts) {
            await Future.delayed(Duration(seconds: min(attempt * 2, 8)));
            continue;
          }
          throw lastError;
        }

        final isValid = await ModemFirmwareCacheStorage.verifyFile(
          partFile,
          expectedSize: expectedSize,
          expectedSha256: expectedSha256,
        );
        if (!isValid) {
          await partFile.delete();
          lastError = Exception('فشل التحقق من سلامة ملف التحديث (SHA-256).');
          if (attempt < maxAttempts) {
            await Future.delayed(Duration(seconds: min(attempt * 2, 8)));
            continue;
          }
          throw lastError;
        }

        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        return await partFile.rename(targetFile.path);
      } catch (e) {
        if (sink != null) {
          try {
            await sink.flush();
            await sink.close();
          } catch (_) {}
        }
        if (_cancelRequested ||
            e.toString().contains('فشل التحقق الأمني') ||
            e.toString().contains('Nginx Basic Auth') ||
            e.toString().contains('تجاوز حد تنزيل')) {
          rethrow;
        }
        lastError = e;
        debugPrint('⚠️ [ModemFirmwareRemote] Download attempt $attempt failed: $e');
        if (attempt < maxAttempts) {
          await Future.delayed(Duration(seconds: min(attempt * 2, 8)));
        }
      }
    }

    throw lastError ?? Exception('تعذر إكمال تنزيل التحديث.');
  }

  Future<http.StreamedResponse> _sendSignedDownloadRequest(
    Uri uri, {
    required int existingBytes,
    required DateTime now,
  }) {
    final headers = buildSignedHeaders(
      uri,
      accept: 'application/octet-stream',
      now: now,
    );
    if (existingBytes > 0) {
      headers['Range'] = 'bytes=$existingBytes-';
    }
    final request = http.Request('GET', uri)..headers.addAll(headers);
    return client.send(request).timeout(const Duration(seconds: 30));
  }

  static DateTime? _parseServerDateHeader(String? rawDate) {
    if (rawDate == null || rawDate.trim().isEmpty) return null;
    try {
      return HttpDate.parse(rawDate.trim());
    } catch (_) {
      return null;
    }
  }

  Uri _resolveReportUri(String sourceHost) {
    final cleanHost = sourceHost.trim().toLowerCase();
    for (final endpoint in checkEndpoints) {
      final parsed = Uri.tryParse(endpoint);
      if (parsed != null &&
          cleanHost.isNotEmpty &&
          parsed.host.toLowerCase() == cleanHost) {
        return parsed.replace(path: reportPath, queryParameters: null);
      }
    }
    if (cleanHost.isNotEmpty) {
      return Uri(scheme: 'https', host: cleanHost, path: reportPath);
    }
    final fallback = Uri.parse(
      checkEndpoints.isNotEmpty ? checkEndpoints.first : productionCheckEndpoint,
    );
    return fallback.replace(path: reportPath, queryParameters: null);
  }

  /// إرسال تقرير حالة تحديث المودم (started | downloaded | flashed_success | failed)
  /// مع التوقيع الرقمي على المسار فقط وتجديد التوقيت تلقائياً عند 401.
  Future<FirmwareReportDeliveryStatus> sendTelemetryReport(
    Map<String, dynamic> payload, {
    String sourceHost = '',
  }) async {
    final uri = _resolveReportUri(sourceHost);
    final encodedBody = utf8.encode(jsonEncode(payload));

    try {
      var response = await _postSignedReport(uri, encodedBody);

      if (response.statusCode == 401) {
        final wwwAuth = response.headers['www-authenticate'] ?? '';
        if (wwwAuth.toLowerCase().contains('basic')) {
          return FirmwareReportDeliveryStatus.retryLater;
        }
        final serverNow = _parseServerDateHeader(response.headers['date']);
        if (serverNow != null) {
          response = await _postSignedReport(uri, encodedBody, now: serverNow);
        }
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return FirmwareReportDeliveryStatus.delivered;
      }
      if (response.statusCode == 400 ||
          response.statusCode == 404 ||
          response.statusCode == 422) {
        debugPrint(
          'ℹ️ [ModemFirmwareReport] Dropping non-retryable ${response.statusCode}: ${response.body}',
        );
        return FirmwareReportDeliveryStatus.dropPermanent;
      }
      debugPrint(
        '⚠️ [ModemFirmwareReport] Deferred ${response.statusCode} for ${uri.host}',
      );
      return FirmwareReportDeliveryStatus.retryLater;
    } catch (e) {
      debugPrint('ℹ️ [ModemFirmwareReport] Send deferred (${uri.host}): $e');
      return FirmwareReportDeliveryStatus.retryLater;
    }
  }

  Future<http.Response> _postSignedReport(
    Uri uri,
    List<int> bodyBytes, {
    DateTime? now,
  }) {
    final headers = buildSignedHeaders(
      uri,
      accept: 'application/json',
      now: now,
    )..['Content-Type'] = 'application/json; charset=utf-8';
    return client
        .post(uri, headers: headers, body: bodyBytes)
        .timeout(const Duration(seconds: 6));
  }
}
