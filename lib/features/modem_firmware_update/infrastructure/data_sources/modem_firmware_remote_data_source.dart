import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/modem_firmware_update_entity.dart';
import '../models/modem_firmware_update_model.dart';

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

class ModemFirmwareRemoteDataSource {
  static const String productionCheckEndpoint =
      'https://sam4g.com/api/agent/modem-firmware/check';
  static const String stagingCheckEndpoint =
      'https://test.sam4g.com/api/agent/modem-firmware/check';

  static const String appPackageId = 'com.sam4g.app_settings';
  static const String userAgentValue = 'Settings-App/1.0.4';
  static const String _signatureSalt = 'linkary_mobile_firmware_secure_salt_2026';

  static final Random _random = Random.secure();

  final http.Client client;
  final List<String> checkEndpoints;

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

  /// فحص التحديثات بالتوازي عبر الخادمين (sam4g.com و test.sam4g.com) مع الحفاظ على الأولوية
  /// وتجاهل أخطاء الخادم غير المتاح طالما استجاب الخادم الآخر بنجاح.
  Future<ModemFirmwareUpdateModel?> checkForUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  }) async {
    final queryParams = <String, String>{
      'android_version': androidVersion,
      if (androidSdk > 0) 'android_sdk': androidSdk.toString(),
      'modem_version': modemIdentity.swVersion,
      if (modemIdentity.hwVersion.isNotEmpty) 'modem_hw_version': modemIdentity.hwVersion,
      if (modemIdentity.modelCode.isNotEmpty) 'modem_model': modemIdentity.modelCode,
      if (modemIdentity.serialNumber.isNotEmpty) 'modem_sn': modemIdentity.serialNumber,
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

  /// تنزيل ملف .bin إلى مجلد مؤقت مع التوقيع الرقمي وحساب التقدم
  Future<File> downloadFirmwareFile({
    required ModemFirmwareUpdateEntity update,
    required void Function(double progress) onProgress,
  }) async {
    final uri = Uri.parse(update.downloadUrl);
    final request = http.Request('GET', uri)
      ..headers.addAll(
        buildSignedHeaders(uri, accept: 'application/octet-stream'),
      );

    var streamedResponse =
        await client.send(request).timeout(const Duration(seconds: 30));

    if (streamedResponse.statusCode == 401) {
      final serverNow = _parseServerDateHeader(streamedResponse.headers['date']);
      if (serverNow != null) {
        await streamedResponse.stream.drain<void>();
        final retryRequest = http.Request('GET', uri)
          ..headers.addAll(
            buildSignedHeaders(
              uri,
              accept: 'application/octet-stream',
              now: serverNow,
            ),
          );
        streamedResponse =
            await client.send(retryRequest).timeout(const Duration(seconds: 30));
      }
    }

    if (streamedResponse.statusCode == 401) {
      throw Exception('فشل التحقق الأمني أثناء طلب ملف التحديث.');
    }

    if (streamedResponse.statusCode == 429) {
      throw Exception('تم تجاوز حد تنزيل التحديثات المسموح، يرجى المحاولة لاحقاً.');
    }

    if (streamedResponse.statusCode != 200) {
      throw Exception(
          'تعذر تنزيل ملف التحديث من الخادم (${streamedResponse.statusCode})');
    }

    final tempDir = await getTemporaryDirectory();
    final safeKey = update.snoozeKey.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final filePath =
        '${tempDir.path}${Platform.pathSeparator}modem_fw_$safeKey.bin';
    final targetFile = File(filePath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }

    final totalBytes = streamedResponse.contentLength ?? update.fileSize;
    int receivedBytes = 0;

    final sink = targetFile.openWrite();
    try {
      await for (final chunk in streamedResponse.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0) {
          onProgress((receivedBytes / totalBytes).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
    } catch (e) {
      await sink.close();
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      rethrow;
    }
    await sink.close();

    if (receivedBytes == 0) {
      if (await targetFile.exists()) await targetFile.delete();
      throw Exception('ملف التحديث الذي تم تنزيله فارغ.');
    }

    return targetFile;
  }

  Future<bool> verifyFileSha256(File file, String expectedSha256) async {
    if (expectedSha256.trim().isEmpty) {
      return true;
    }
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase() ==
        expectedSha256.trim().toLowerCase();
  }

  static DateTime? _parseServerDateHeader(String? rawDate) {
    if (rawDate == null || rawDate.trim().isEmpty) return null;
    try {
      return HttpDate.parse(rawDate.trim());
    } catch (_) {
      return null;
    }
  }
}
