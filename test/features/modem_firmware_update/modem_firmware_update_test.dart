import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linkary/features/modem_firmware_update/domain/entities/modem_firmware_update_entity.dart';
import 'package:linkary/features/modem_firmware_update/domain/repositories/modem_firmware_repository.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/check_modem_firmware_update_usecase.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/download_modem_firmware_usecase.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/install_modem_firmware_usecase.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_firmware_cache_storage.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_firmware_local_storage.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_firmware_remote_data_source.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_local_firmware_data_source.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/models/modem_firmware_update_model.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/repositories_impl/modem_firmware_repository_impl.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/services/firmware_background_download_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeModemFirmwareRepository implements ModemFirmwareRepository {
  final ModemDeviceIdentity identity;
  final ModemFirmwareUpdateEntity? update;
  bool snoozed;
  File? cachedFile;
  bool downloadCalled = false;
  bool installCalled = false;

  _FakeModemFirmwareRepository({
    required this.identity,
    this.update,
    this.snoozed = false,
    this.cachedFile,
  });

  @override
  Future<ModemDeviceIdentity> getModemIdentity() async => identity;

  @override
  Future<ModemDeviceIdentity> refreshBatteryStatus(
    ModemDeviceIdentity current,
  ) async =>
      current;

  @override
  Future<ModemFirmwareUpdateEntity?> checkAvailableUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  }) async =>
      update;

  @override
  Future<File?> getCachedVerifiedFirmware(
    ModemFirmwareUpdateEntity target,
  ) async =>
      cachedFile;

  @override
  Future<bool> isReleaseSnoozed(String snoozeKey) async => snoozed;

  @override
  Future<void> snoozeRelease(String snoozeKey, int hours) async {
    snoozed = true;
  }

  @override
  Future<void> clearSnooze(String snoozeKey) async {
    snoozed = false;
  }

  @override
  Stream<FirmwareUpdateProgress> downloadFirmware({
    required ModemFirmwareUpdateEntity update,
  }) async* {
    downloadCalled = true;
    yield const FirmwareUpdateProgress(
      stage: FirmwareInstallStage.readyToInstall,
      progress: 1.0,
      message: 'تم التنزيل',
    );
  }

  @override
  Future<void> cancelDownload() async {}

  @override
  Stream<FirmwareUpdateProgress> installCachedFirmware({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  }) async* {
    installCalled = true;
    yield const FirmwareUpdateProgress(
      stage: FirmwareInstallStage.completed,
      progress: 1.0,
      message: 'تم التثبيت',
    );
  }

  @override
  Future<void> reportFirmwareStatus(ModemFirmwareStatusReport report) async {}

  @override
  Future<void> flushPendingReports() async {}
}

class _FakeBackgroundBridge extends FirmwareBackgroundDownloadBridge {
  bool keepScreenOnEnabled = false;
  bool locksAcquired = false;
  bool locksReleased = false;
  bool processBoundToWifi = false;
  bool processUnboundFromWifi = false;

  @override
  Future<bool> startUidtDownload({
    required ModemFirmwareUpdateEntity update,
    required File targetFile,
    required File partFile,
  }) async =>
      false;

  @override
  Future<void> scheduleWorkManagerFallback({
    required ModemFirmwareUpdateEntity update,
    required File targetFile,
    required File partFile,
  }) async {}

  @override
  Future<void> cancelWorkManagerFallback() async {}

  @override
  Future<void> cancelNativeDownload() async {}

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    keepScreenOnEnabled = enabled;
  }

  @override
  Future<void> acquireTransferLocks() async {
    locksAcquired = true;
  }

  @override
  Future<void> releaseTransferLocks() async {
    locksReleased = true;
  }

  @override
  Future<bool> bindProcessToModemWifi(bool enabled) async {
    if (enabled) {
      processBoundToWifi = true;
    } else {
      processUnboundFromWifi = true;
    }
    return true;
  }

  @override
  Future<Map<String, dynamic>> getModemWifiDiagnostics() async => {
        'isHotspotEnabled': false,
        'txLinkSpeedMbps': 72,
      };
}

class _CapturedDirectReq {
  final Map<String, String> headers = {};
  final List<int> body = [];
  bool? persistentConnection;
  bool? bufferOutput;
  bool? followRedirects;
  int contentLength = -1;
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, String> _map;
  _FakeHttpHeaders(this._map);

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = value.toString();
  }

  @override
  void removeAll(String name) {
    _map.remove(name.toLowerCase());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _body;

  _FakeHttpClientResponse(this.statusCode, this._body);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_body).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final _CapturedDirectReq record;
  final Future<HttpClientResponse> Function(_CapturedDirectReq) onClose;

  _FakeHttpClientRequest(this.record, this.onClose);

  @override
  late HttpHeaders headers = _FakeHttpHeaders(record.headers);

  @override
  bool get persistentConnection => record.persistentConnection ?? true;
  @override
  set persistentConnection(bool value) => record.persistentConnection = value;

  @override
  bool get bufferOutput => record.bufferOutput ?? true;
  @override
  set bufferOutput(bool value) => record.bufferOutput = value;

  @override
  bool get followRedirects => record.followRedirects ?? true;
  @override
  set followRedirects(bool value) => record.followRedirects = value;

  @override
  int get contentLength => record.contentLength;
  @override
  set contentLength(int value) => record.contentLength = value;

  @override
  void add(List<int> data) {
    record.body.addAll(data);
  }

  @override
  Future<void> flush() async {}

  @override
  Future<HttpClientResponse> close() => onClose(record);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeDirectHttpClient implements HttpClient {
  final Future<HttpClientResponse> Function(_CapturedDirectReq) handler;

  _FakeDirectHttpClient(this.handler);

  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    return _FakeHttpClientRequest(_CapturedDirectReq(), handler);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleIdentity = ModemDeviceIdentity(
    swVersion: 'Mobile.Router.B15',
    hwVersion: 'Mobile.Router.H02',
    serialNumber: 'M561025610009192',
    modelCode: 'M56',
    deviceType: 'mifi',
    platform: 'ASR',
    batteryCapacity: 70,
    isCharging: false,
  );

  ModemFirmwareUpdateEntity makeUpdate({
    int releaseId = 7,
    int fileSize = 1024,
    String fileSha256 = '',
    String sourceHost = 'test.sam4g.com',
  }) {
    return ModemFirmwareUpdateEntity(
      releaseId: releaseId,
      title: 'تحديث توافق أندرويد 17',
      message: 'يحسن التوافق والاستقرار.',
      targetAndroidVersion: '17',
      modemModel: 'M56',
      targetModemVersion: 'Mobile.Router.B19',
      currentModemVersion: 'Mobile.Router.B15',
      downloadUrl: 'https://$sourceHost/api/agent/modem-firmware/download/$releaseId',
      fileName: 'fw_b19.bin',
      fileSize: fileSize,
      fileSha256: fileSha256,
      isMandatory: false,
      remindAfterHours: 24,
      sourceHost: sourceHost,
    );
  }

  group('ModemDeviceIdentity strict battery policy', () {
    test('requires battery >= 45% even when charger is connected', () {
      const chargingAt40 = ModemDeviceIdentity(
        swVersion: 'Mobile.Router.B15',
        hwVersion: 'H02',
        serialNumber: 'M561025610009192',
        modelCode: 'M56',
        deviceType: 'mifi',
        platform: 'ASR',
        batteryCapacity: 40,
        isCharging: true,
      );
      const chargingAt44 = ModemDeviceIdentity(
        swVersion: 'Mobile.Router.B15',
        hwVersion: 'H02',
        serialNumber: 'M561025610009192',
        modelCode: 'M56',
        deviceType: 'mifi',
        platform: 'ASR',
        batteryCapacity: 44,
        isCharging: true,
      );
      const dischargingAt45 = ModemDeviceIdentity(
        swVersion: 'Mobile.Router.B15',
        hwVersion: 'H02',
        serialNumber: 'M561025610009192',
        modelCode: 'M56',
        deviceType: 'mifi',
        platform: 'ASR',
        batteryCapacity: 45,
        isCharging: false,
      );

      expect(chargingAt40.hasSufficientBattery, isFalse);
      expect(chargingAt44.hasSufficientBattery, isFalse);
      expect(dischargingAt45.hasSufficientBattery, isTrue);
    });
  });

  group('ModemFirmwareUpdateModel', () {
    test('parses Laravel API response payload and resolves relative download_url', () {
      final model = ModemFirmwareUpdateModel.fromJson(
        {
          'release_id': 7,
          'title': 'تحديث توافق أندرويد 17',
          'message': 'يحسن هذا التحديث الاتصال على أندرويد 17.',
          'target_android_version': '17',
          'min_android_sdk': 37,
          'max_android_sdk': 37,
          'modem_model': 'M56',
          'target_modem_version': 'Mobile.Router.B19',
          'current_modem_version': 'Mobile.Router.B15',
          'download_url': '/api/agent/modem-firmware/download/7',
          'file_name': 'fw_b19.bin',
          'file_size': 16441344,
          'file_sha256': 'ABCDEF1234',
          'is_mandatory': false,
          'remind_after_hours': 24,
        },
        sourceOrigin: 'https://test.sam4g.com',
        sourceHost: 'test.sam4g.com',
      );

      expect(model.releaseId, 7);
      expect(model.targetAndroidVersion, '17');
      expect(model.targetModemVersion, 'Mobile.Router.B19');
      expect(
        model.downloadUrl,
        'https://test.sam4g.com/api/agent/modem-firmware/download/7',
      );
      expect(model.fileSha256, 'abcdef1234');
      expect(model.remindAfterHours, 24);
      expect(model.isMandatory, isFalse);
      expect(model.isFromTestServer, isTrue);
      expect(model.snoozeKey, 'test.sam4g.com_7');
    });
  });

  group('ModemFirmwareLocalStorage', () {
    test('stores 24h snooze per host_releaseId and clears properly', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = ModemFirmwareLocalStorage(sharedPreferences: prefs);

      expect(await storage.isSnoozed('test.sam4g.com_10'), isFalse);
      expect(await storage.isSnoozed('sam4g.com_10'), isFalse);

      await storage.snoozeRelease('test.sam4g.com_10', 24);
      expect(await storage.isSnoozed('test.sam4g.com_10'), isTrue);
      expect(await storage.isSnoozed('sam4g.com_10'), isFalse);

      await storage.clearSnooze('test.sam4g.com_10');
      expect(await storage.isSnoozed('test.sam4g.com_10'), isFalse);
    });

    test('treats expired snooze timestamp as not snoozed', () async {
      final pastMillis = DateTime.now()
          .subtract(const Duration(minutes: 1))
          .millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'modem_firmware_snooze_until_sam4g.com_5': pastMillis,
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = ModemFirmwareLocalStorage(sharedPreferences: prefs);

      expect(await storage.isSnoozed('sam4g.com_5'), isFalse);
    });
  });

  group('ModemFirmwareCacheStorage', () {
    test('verifies cached file once, promotes completed .part, and cleans stale files', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_cache_test_');
      try {
        final payload = List<int>.generate(2048, (i) => i % 256);
        final payloadSha = sha256.convert(payload).toString();
        final update = makeUpdate(
          releaseId: 12,
          fileSize: payload.length,
          fileSha256: payloadSha,
        );

        final cacheStorage = ModemFirmwareCacheStorage(
          baseDirProvider: () async => tempDir,
        );

        // 1. Missing initially
        expect(await cacheStorage.getVerifiedCachedFile(update), isNull);

        // 2. Completed .part gets promoted automatically to .bin
        final partFile = await cacheStorage.partFileFor(update);
        await partFile.writeAsBytes(payload);

        final promoted = await cacheStorage.getVerifiedCachedFile(update);
        expect(promoted, isNotNull);
        expect(await promoted!.exists(), isTrue);
        expect(promoted.path.endsWith('.bin'), isTrue);
        expect(await partFile.exists(), isFalse);

        // 3. Corrupted cached file is rejected
        await promoted.writeAsBytes(List<int>.filled(payload.length, 0));
        expect(await cacheStorage.getVerifiedCachedFile(update), isNull);

        // 4. Stale release files are removed while current release files are kept
        final cacheDir = await cacheStorage.getCacheDirectory();
        final oldFile = File('${cacheDir.path}${Platform.pathSeparator}fw_test.sam4g.com_1_old.bin');
        await oldFile.writeAsBytes([1, 2, 3]);
        await promoted.writeAsBytes(payload);

        await cacheStorage.cleanupStaleFiles(update);
        expect(await oldFile.exists(), isFalse);
        expect(await promoted.exists(), isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('ModemFirmwareRemoteDataSource', () {
    test('signs requests with valid HMAC-SHA256 headers matching uri.path', () {
      final uri = Uri.parse(
        'https://sam4g.com/api/agent/modem-firmware/check?android_version=17',
      );
      final fixedTime = DateTime.fromMillisecondsSinceEpoch(1795708200 * 1000);
      final headers = ModemFirmwareRemoteDataSource.buildSignedHeaders(
        uri,
        accept: 'application/json',
        now: fixedTime,
        customNonce: '1795708200_testnonce',
      );

      expect(headers['X-App-Package'], 'com.sam4g.app_settings');
      expect(headers['X-Timestamp'], '1795708200');
      expect(headers['X-Request-Nonce'], '1795708200_testnonce');
      expect(headers['Accept'], 'application/json');

      const expectedPayload = '1795708200:1795708200_testnonce:/api/agent/modem-firmware/check';
      final expectedSig = Hmac(
        sha256,
        utf8.encode('linkary_mobile_firmware_secure_salt_2026'),
      ).convert(utf8.encode(expectedPayload)).toString();

      expect(headers['X-App-Signature'], expectedSig);
    });

    test('checks both sam4g.com and test.sam4g.com in priority order with HMAC headers', () async {
      final visitedHosts = <String>[];
      final mockClient = MockClient((request) async {
        visitedHosts.add(request.url.host);
        expect(request.headers['X-App-Package'], 'com.sam4g.app_settings');
        expect(request.headers['X-Timestamp'], isNotEmpty);
        expect(request.headers['X-Request-Nonce'], isNotEmpty);
        expect(request.headers['X-App-Signature'], isNotEmpty);

        if (request.url.host == 'sam4g.com') {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'success': true,
              'update_available': false,
              'data': null,
            })),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'update_available': true,
            'data': {
              'release_id': 1,
              'title': 'تحديث أندرويد 17',
              'message': 'مهم لأندرويد 17',
              'target_android_version': '17',
              'modem_model': 'M56',
              'target_modem_version': 'Mobile.Router.B19',
              'download_url': '/api/agent/modem-firmware/download/1',
              'file_name': 'fw.bin',
              'file_size': 1024,
              'file_sha256': '',
              'is_mandatory': false,
              'remind_after_hours': 24,
            },
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: ModemFirmwareRemoteDataSource.defaultEndpointsForBuild(
          isDebug: false,
        ),
      );

      final result = await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: sampleIdentity,
        appVersion: '1.0.4+13',
      );

      expect(visitedHosts, containsAll(['sam4g.com', 'test.sam4g.com']));
      expect(result, isNotNull);
      expect(result!.sourceHost, 'test.sam4g.com');
      expect(
        result.downloadUrl,
        'https://test.sam4g.com/api/agent/modem-firmware/download/1',
      );
    });

    test('falls back cleanly when one server returns 500 and the other returns update', () async {
      final mockClient = MockClient((request) async {
        if (request.url.host == 'test.sam4g.com') {
          return http.Response('Server Error', 500);
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'update_available': true,
            'data': {
              'release_id': 2,
              'title': 'تحديث الإنتاج',
              'message': 'تحديث رسمي',
              'modem_model': 'M56',
              'target_modem_version': 'Mobile.Router.B19',
              'download_url': 'https://sam4g.com/api/agent/modem-firmware/download/2',
              'file_size': 2048,
            },
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: ModemFirmwareRemoteDataSource.defaultEndpointsForBuild(
          isDebug: true,
        ),
      );

      final result = await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: sampleIdentity,
        appVersion: '1.0.4+13',
      );

      expect(result, isNotNull);
      expect(result!.sourceHost, 'sam4g.com');
      expect(result.releaseId, 2);
    });

    test('returns null if one server succeeds with no update even if the other errors', () async {
      final mockClient = MockClient((request) async {
        if (request.url.host == 'test.sam4g.com') {
          return http.Response('Not Found', 404);
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'update_available': false,
            'data': null,
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: ModemFirmwareRemoteDataSource.defaultEndpointsForBuild(
          isDebug: false,
        ),
      );

      final result = await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: sampleIdentity,
        appVersion: '1.0.4+13',
      );

      expect(result, isNull);
    });

    test('includes modem_imei in check query params when valid 15-digit IMEI exists and omits it when missing', () async {
      final capturedRequests = <http.Request>[];
      final mockClient = MockClient((request) async {
        capturedRequests.add(request);
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'update_available': false,
            'data': null,
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: const ['https://test.sam4g.com/api/agent/modem-firmware/check'],
      );

      final identityWithImei = sampleIdentity.copyWith(imei: ' 861234567890123 ');
      await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: identityWithImei,
        appVersion: '1.0.5',
      );

      final identityWithoutImei = sampleIdentity.copyWith(imei: 'N/A');
      await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: identityWithoutImei,
        appVersion: '1.0.5',
      );

      expect(capturedRequests.length, 2);
      final reqWithImei = capturedRequests[0];
      expect(reqWithImei.url.queryParameters['modem_imei'], '861234567890123');
      expect(reqWithImei.url.queryParameters['modem_sn'], 'M561025610009192');

      // Verify X-App-Signature continues signing only {ts}:{nonce}:/api/agent/modem-firmware/check
      final ts = reqWithImei.headers['X-Timestamp']!;
      final nonce = reqWithImei.headers['X-Request-Nonce']!;
      final expectedSig = Hmac(
        sha256,
        utf8.encode('linkary_mobile_firmware_secure_salt_2026'),
      ).convert(utf8.encode('$ts:$nonce:/api/agent/modem-firmware/check')).toString();
      expect(reqWithImei.headers['X-App-Signature'], expectedSig);

      expect(capturedRequests[1].url.queryParameters.containsKey('modem_imei'), isFalse);
    });

    test('throws only when ALL servers fail', () async {
      final mockClient = MockClient((request) async {
        return http.Response('Service Unavailable', 503);
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: ModemFirmwareRemoteDataSource.defaultEndpointsForBuild(
          isDebug: false,
        ),
      );

      await expectLater(
        ds.checkForUpdate(
          androidVersion: '17',
          androidSdk: 37,
          modemIdentity: sampleIdentity,
          appVersion: '1.0.4+13',
        ),
        throwsException,
      );
    });

    test('throws descriptive rate limit error when all servers return 429', () async {
      final mockClient = MockClient((request) async {
        return http.Response('Too Many Requests', 429);
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: ModemFirmwareRemoteDataSource.defaultEndpointsForBuild(
          isDebug: false,
        ),
      );

      await expectLater(
        ds.checkForUpdate(
          androidVersion: '17',
          androidSdk: 37,
          modemIdentity: sampleIdentity,
          appVersion: '1.0.4+13',
        ),
        throwsA(
          predicate((e) => e.toString().contains('تجاوز الحد المسموح')),
        ),
      );
    });

    test('retries once using server Date header when clock skew causes 401', () async {
      int attempts = 0;
      String? secondTimestamp;
      final serverDate = HttpDate.format(DateTime.utc(2026, 11, 26, 20, 20, 0));
      final expectedServerTs =
          (DateTime.utc(2026, 11, 26, 20, 20, 0).millisecondsSinceEpoch ~/ 1000)
              .toString();

      final mockClient = MockClient((request) async {
        attempts++;
        if (attempts == 1) {
          return http.Response(
            '{"success":false,"message":"unauthorized"}',
            401,
            headers: {'date': serverDate, 'content-type': 'application/json'},
          );
        }
        secondTimestamp = request.headers['X-Timestamp'];
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'update_available': true,
            'data': {
              'release_id': 1,
              'title': 'تحديث أندرويد 17',
              'message': 'مهم',
              'target_android_version': '17',
              'modem_model': 'M56',
              'target_modem_version': 'Mobile.Router.B19',
              'download_url': '/api/agent/modem-firmware/download/1',
              'file_size': 16433152,
            },
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: const ['https://test.sam4g.com/api/agent/modem-firmware/check'],
      );

      final result = await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: sampleIdentity,
        appVersion: '1.0.4+13',
      );

      expect(attempts, 2);
      expect(secondTimestamp, expectedServerTs);
      expect(result, isNotNull);
      expect(result!.targetModemVersion, 'Mobile.Router.B19');
    });

    test('returns null if modem already runs target_modem_version', () async {
      final mockClient = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'update_available': true,
            'data': {
              'release_id': 1,
              'title': 'تحديث',
              'message': 'رسالة',
              'modem_model': 'M56',
              'target_modem_version': 'Mobile.Router.B15',
              'download_url': 'https://sam4g.com/api/agent/modem-firmware/download/1',
              'file_size': 1024,
            },
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ds = ModemFirmwareRemoteDataSource(client: mockClient);
      final result = await ds.checkForUpdate(
        androidVersion: '17',
        androidSdk: 37,
        modemIdentity: sampleIdentity,
        appVersion: '1.0.4+13',
      );

      expect(result, isNull);
    });

    test('resumes partial .part download using HTTP 206 Range and verifies SHA-256', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_resume_206_');
      try {
        final fullBytes = List<int>.generate(1024, (i) => (i * 7) % 256);
        final expectedSha = sha256.convert(fullBytes).toString();
        final firstHalf = fullBytes.sublist(0, 512);
        final secondHalf = fullBytes.sublist(512);

        final partFile = File('${tempDir.path}${Platform.pathSeparator}fw.bin.part');
        final targetFile = File('${tempDir.path}${Platform.pathSeparator}fw.bin');
        await partFile.writeAsBytes(firstHalf);

        String? observedRangeHeader;
        final mockClient = MockClient.streaming((request, bodyStream) async {
          observedRangeHeader = request.headers['Range'];
          return http.StreamedResponse(
            Stream.value(secondHalf),
            206,
            contentLength: secondHalf.length,
            headers: {
              'content-range': 'bytes 512-1023/1024',
              'accept-ranges': 'bytes',
            },
          );
        });

        final ds = ModemFirmwareRemoteDataSource(client: mockClient);
        int lastReceived = 0;
        final resultFile = await ds.downloadResumableToPath(
          downloadUrl: 'https://test.sam4g.com/api/agent/modem-firmware/download/1',
          targetFile: targetFile,
          partFile: partFile,
          expectedSize: fullBytes.length,
          expectedSha256: expectedSha,
          onProgress: (received, total, speed) {
            lastReceived = received;
          },
        );

        expect(observedRangeHeader, 'bytes=512-');
        expect(lastReceived, fullBytes.length);
        expect(await resultFile.readAsBytes(), fullBytes);
        expect(await partFile.exists(), isFalse);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('auto-retries after mid-stream disconnect without losing .part progress', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_autoretry_');
      try {
        final fullBytes = List<int>.generate(1000, (i) => i % 251);
        final expectedSha = sha256.convert(fullBytes).toString();
        final targetFile = File('${tempDir.path}${Platform.pathSeparator}fw.bin');
        final partFile = File('${tempDir.path}${Platform.pathSeparator}fw.bin.part');

        int callCount = 0;
        String? secondCallRange;

        final mockClient = MockClient.streaming((request, bodyStream) async {
          callCount++;
          if (callCount == 1) {
            // انقطاع الاتصال عند 400 بايت من أصل 1000
            return http.StreamedResponse(
              Stream.value(fullBytes.sublist(0, 400)),
              200,
              contentLength: fullBytes.length,
            );
          }
          secondCallRange = request.headers['Range'];
          return http.StreamedResponse(
            Stream.value(fullBytes.sublist(400)),
            206,
            contentLength: 600,
          );
        });

        final ds = ModemFirmwareRemoteDataSource(client: mockClient);
        final result = await ds.downloadResumableToPath(
          downloadUrl: 'https://test.sam4g.com/api/agent/modem-firmware/download/1',
          targetFile: targetFile,
          partFile: partFile,
          expectedSize: fullBytes.length,
          expectedSha256: expectedSha,
          onProgress: (_, _, _) {},
        );

        expect(callCount, 2);
        expect(secondCallRange, 'bytes=400-');
        expect(await result.readAsBytes(), fullBytes);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('overwrites cleanly if server ignores Range and returns 200 OK', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_fallback_200_');
      try {
        final fullBytes = List<int>.generate(512, (i) => (i + 3) % 256);
        final expectedSha = sha256.convert(fullBytes).toString();
        final partFile = File('${tempDir.path}${Platform.pathSeparator}fw.bin.part');
        final targetFile = File('${tempDir.path}${Platform.pathSeparator}fw.bin');
        await partFile.writeAsBytes(fullBytes.sublist(0, 128));

        final mockClient = MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(fullBytes),
            200,
            contentLength: fullBytes.length,
          );
        });

        final ds = ModemFirmwareRemoteDataSource(client: mockClient);
        final result = await ds.downloadResumableToPath(
          downloadUrl: 'https://test.sam4g.com/api/agent/modem-firmware/download/1',
          targetFile: targetFile,
          partFile: partFile,
          expectedSize: fullBytes.length,
          expectedSha256: expectedSha,
          onProgress: (_, _, _) {},
        );

        expect(await result.readAsBytes(), fullBytes);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('distinguishes Nginx Basic Auth 401 from HMAC signature failure on download', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_basic_401_');
      try {
        final mockClient = MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(utf8.encode('401 Authorization Required')),
            401,
            headers: {
              'www-authenticate': 'Basic realm="Restricted Staging Area"',
              'content-type': 'text/html',
            },
          );
        });

        final ds = ModemFirmwareRemoteDataSource(client: mockClient);
        await expectLater(
          ds.downloadResumableToPath(
            downloadUrl: 'https://test.sam4g.com/api/agent/modem-firmware/download/1',
            targetFile: File('${tempDir.path}${Platform.pathSeparator}fw.bin'),
            partFile: File('${tempDir.path}${Platform.pathSeparator}fw.bin.part'),
            expectedSize: 1024,
            expectedSha256: '',
            onProgress: (_, _, _) {},
          ),
          throwsA(
            predicate((e) => e.toString().contains('Nginx Basic Auth')),
          ),
        );
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('ModemLocalFirmwareDataSource', () {
    test('getModemIdentity extracts 15-digit IMEI from get_device_info and ignores invalid placeholders', () async {
      final validClient = MockClient((request) async {
        final method = request.url.queryParameters['method'];
        if (method == 'get_ww_version') {
          return http.Response('{"sw_ver":"Mobile.Router.B15","hw_ver":"H02"}', 200);
        }
        if (method == 'get_device_info') {
          return http.Response(
            '{"result":0,"sn":"M561025610009192","IMEI":"352060983444058","device_type":"mifi","platform":"ASR"}',
            200,
          );
        }
        if (method == 'get_bat_info') {
          return http.Response('{"capacity":85,"status":0}', 200);
        }
        return http.Response('{}', 200);
      });

      final dsValid = ModemLocalFirmwareDataSource(
        rawClient: validClient,
        sessionIdProvider: ({bool forceRenew = false}) async => 'TEST_CGISID',
      );
      final idValid = await dsValid.getModemIdentity();
      expect(idValid.imei, '352060983444058');
      expect(idValid.serialNumber, 'M561025610009192');
      expect(idValid.modelCode, 'M56');

      final noImeiClient = MockClient((request) async {
        final method = request.url.queryParameters['method'];
        if (method == 'get_ww_version') {
          return http.Response('{"sw_ver":"Mobile.Router.B15","hw_ver":"H02"}', 200);
        }
        if (method == 'get_device_info') {
          return http.Response(
            '{"result":0,"sn":"M561025610009192","IMEI":"N/A","device_type":"mifi","platform":"ASR"}',
            200,
          );
        }
        if (method == 'get_bat_info') {
          return http.Response('{"capacity":85,"status":0}', 200);
        }
        return http.Response('{}', 200);
      });

      final dsInvalid = ModemLocalFirmwareDataSource(
        rawClient: noImeiClient,
        sessionIdProvider: ({bool forceRenew = false}) async => 'TEST_CGISID',
      );
      final idInvalid = await dsInvalid.getModemIdentity();
      expect(idInvalid.imei, isEmpty);
    });

    test('resolves model code from serial number', () {
      expect(
        ModemLocalFirmwareDataSource.resolveModelCodeFromSn('M561025610009192'),
        'M56',
      );
      expect(
        ModemLocalFirmwareDataSource.resolveModelCodeFromSn('SAM4G-M5012345'),
        'M50',
      );
    });

    test('refreshBatteryStrict reads latest capacity and charging flag', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.queryParameters['path'], 'aoc');
        expect(request.url.queryParameters['method'], 'get_bat_info');
        return http.Response('{"capacity": 42, "status": 1}', 200);
      });

      final ds = ModemLocalFirmwareDataSource(
        rawClient: mockClient,
        sessionIdProvider: ({bool forceRenew = false}) async => 'TEST_CGISID',
      );

      final refreshed = await ds.refreshBatteryStrict(sampleIdentity);
      expect(refreshed.batteryCapacity, 42);
      expect(refreshed.isCharging, isTrue);
      expect(refreshed.hasSufficientBattery, isFalse);
    });

    test('uploads firmware in 1MB chunks with total size in first Content-Type header', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_test_');
      try {
        const totalSize = 256 * 1024 + 512; // 256KB + 512B => 2 chunks
        final binFile = File('${tempDir.path}${Platform.pathSeparator}test.bin');
        await binFile.writeAsBytes(List<int>.filled(totalSize, 0xAB));

        final capturedHeaders = <Map<String, String>>[];
        final capturedSizes = <int>[];
        final capturedPaths = <String>[];

        final mockClient = MockClient((request) async {
          capturedPaths.add('${request.url.path}?${request.url.query}');
          capturedHeaders.add(Map<String, String>.from(request.headers));
          capturedSizes.add(request.bodyBytes.length);
          return http.Response('<upload_status>0</upload_status>', 200);
        });

        final ds = ModemLocalFirmwareDataSource(
          rawClient: mockClient,
          sessionIdProvider: ({bool forceRenew = false}) async => 'TEST_CGISID',
        );

        final progressValues = <double>[];
        await ds.uploadFirmwareFile(
          binFile,
          onProgress: progressValues.add,
        );

        expect(capturedPaths, [
          '/file.cgi?Action=Upload&file=upgrade',
          '/file.cgi?Action=Upload&file=upgrade',
        ]);
        expect(capturedSizes, [256 * 1024, 512]);
        expect(capturedHeaders[0]['Content-Type'], 'application/octet-stream, $totalSize');
        expect(capturedHeaders[1]['Content-Type'], 'application/octet-stream');
        expect(capturedHeaders[0]['Cookie'], 'CGISID=TEST_CGISID');
        expect(capturedHeaders[0]['X-Requested-With'], 'XMLHttpRequest');
        expect(capturedHeaders[0]['Referer'], 'http://mobile.router/html/firmware.html');
        expect(progressValues.last, 1.0);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('uploads via direct non-keep-alive HttpClient socket with adaptive chunk step-down on abrupt close', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_direct_socket_');
      try {
        const totalSize = 256 * 1024 + 100;
        final payload = List<int>.generate(totalSize, (i) => i % 256);
        final binFile = File('${tempDir.path}${Platform.pathSeparator}direct.bin');
        await binFile.writeAsBytes(payload);

        int uploadRequests = 0;
        int clearStateCalls = 0;
        final capturedRecords = <_CapturedDirectReq>[];
        final receivedBody = <int>[];

        final mockControlClient = MockClient((request) async {
          if (request.url.queryParameters['method'] == 'clear_failed_state') {
            clearStateCalls++;
          }
          return http.Response('{}', 200);
        });

        final dsDirect = ModemLocalFirmwareDataSource(
          rawClient: mockControlClient,
          enablePacketPacing: false,
          directHttpClientFactory: () => _FakeDirectHttpClient((req) async {
            uploadRequests++;
            if (uploadRequests == 1) {
              throw const HttpException('Connection closed before full header was received');
            }
            capturedRecords.add(req);
            receivedBody.addAll(req.body);
            return _FakeHttpClientResponse(200, utf8.encode('<upload_status>0</upload_status>'));
          }),
          sessionIdProvider: ({bool forceRenew = false}) async => 'DIRECT_SID',
        );

        final progressHistory = <double>[];
        await dsDirect.uploadFirmwareFile(
          binFile,
          onProgress: progressHistory.add,
        );

        expect(clearStateCalls, 1); // cleared even when chunk0 (offset 0) failed
        // Attempt 1 (256KB) dropped -> Attempt 2 steps down to 64KB => 5 chunks (4 x 64KB + 100B)
        expect(uploadRequests, 6);
        expect(capturedRecords.length, 5);
        expect(capturedRecords[0].persistentConnection, isFalse);
        expect(capturedRecords[0].bufferOutput, isFalse);
        expect(capturedRecords[0].headers['connection'], 'close');
        expect(capturedRecords[0].headers['cookie'], 'CGISID=DIRECT_SID');
        expect(capturedRecords[0].headers['x-requested-with'], 'XMLHttpRequest');
        expect(capturedRecords[0].headers['referer'], 'http://mobile.router/html/firmware.html');
        expect(capturedRecords[0].headers['content-type'], 'application/octet-stream, $totalSize');
        expect(capturedRecords[1].headers['content-type'], 'application/octet-stream');
        expect(capturedRecords[0].contentLength, 64 * 1024);
        expect(capturedRecords[1].contentLength, 64 * 1024);
        expect(capturedRecords[4].contentLength, 100);
        expect(receivedBody, payload);
        expect(progressHistory.length, greaterThan(5));
        expect(progressHistory.last, 1.0);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('switches directly to 64KB->32KB small-frame paced mode when weak Wi-Fi is signaled', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_weak_wifi_');
      try {
        const totalSize = 70 * 1024;
        final payload = List<int>.generate(totalSize, (i) => i % 256);
        final binFile = File('${tempDir.path}${Platform.pathSeparator}weak.bin');
        await binFile.writeAsBytes(payload);

        int reqCount = 0;
        final sizes = <int>[];
        final received = <int>[];
        final ds = ModemLocalFirmwareDataSource(
          enablePacketPacing: false,
          directHttpClientFactory: () => _FakeDirectHttpClient((req) async {
            reqCount++;
            if (reqCount == 1) {
              throw TimeoutException('Future not completed');
            }
            sizes.add(req.contentLength);
            received.addAll(req.body);
            return _FakeHttpClientResponse(200, utf8.encode('<upload_status>0</upload_status>'));
          }),
          sessionIdProvider: ({bool forceRenew = false}) async => 'WEAK_SID',
        );

        await ds.uploadFirmwareFile(
          binFile,
          preferResilientWifi: true,
          onProgress: (_) {},
        );

        // Resilient Attempt 1 (64KB) timed out -> Attempt 2 (32KB): 32KB + 32KB + 6KB
        expect(sizes, [32 * 1024, 32 * 1024, 6 * 1024]);
        expect(received, payload);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('UseCases & Repository safety rules', () {
    test('CheckModemFirmwareUpdateUseCase reports cached readiness and snooze behavior', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_usecase_');
      try {
        final cached = File('${tempDir.path}${Platform.pathSeparator}ready.bin');
        await cached.writeAsBytes([1, 2, 3, 4]);

        final update = makeUpdate(releaseId: 3, fileSize: 4);
        final repo = _FakeModemFirmwareRepository(
          identity: sampleIdentity,
          update: update,
          snoozed: true,
          cachedFile: cached,
        );
        final useCase = CheckModemFirmwareUpdateUseCase(repository: repo);

        final autoResult = await useCase.execute(
          androidVersion: '17',
          androidSdk: 37,
          appVersion: '1.0.4+13',
          ignoreSnooze: false,
        );
        expect(autoResult.isSnoozed, isTrue);
        expect(autoResult.isDownloadedAndReady, isTrue);

        final manualResult = await useCase.execute(
          androidVersion: '17',
          androidSdk: 37,
          appVersion: '1.0.4+13',
          ignoreSnooze: true,
        );
        expect(manualResult.isSnoozed, isFalse);
        expect(manualResult.isDownloadedAndReady, isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('Download and Install use cases delegate cleanly', () async {
      final update = makeUpdate();
      final repo = _FakeModemFirmwareRepository(
        identity: sampleIdentity,
        update: update,
      );
      final downloadUC = DownloadModemFirmwareUseCase(repository: repo);
      final installUC = InstallModemFirmwareUseCase(repository: repo);

      await downloadUC.execute(update: update).drain<void>();
      await installUC.execute(update: update, identity: sampleIdentity).drain<void>();

      expect(repo.downloadCalled, isTrue);
      expect(repo.installCalled, isTrue);
    });

    test('ModemFirmwareRepositoryImpl skips download if cached and blocks install when battery < 45% even if charging', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_repo_safety_');
      try {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final payload = List<int>.generate(256, (i) => i);
        final payloadSha = sha256.convert(payload).toString();
        final update = makeUpdate(
          releaseId: 9,
          fileSize: payload.length,
          fileSha256: payloadSha,
        );

        final cacheStorage = ModemFirmwareCacheStorage(
          baseDirProvider: () async => tempDir,
        );
        final target = await cacheStorage.targetFileFor(update);
        await target.writeAsBytes(payload);

        int remoteCalls = 0;
        int uploadCalls = 0;

        final remoteMock = MockClient((request) async {
          remoteCalls++;
          return http.Response('should not download', 500);
        });

        final localMock = MockClient((request) async {
          if (request.url.path == '/api.cgi' &&
              request.url.queryParameters['method'] == 'get_bat_info') {
            return http.Response('{"capacity": 42, "status": 1}', 200);
          }
          if (request.url.path == '/file.cgi') {
            uploadCalls++;
          }
          return http.Response('{}', 200);
        });

        final bridge = _FakeBackgroundBridge();
        final repo = ModemFirmwareRepositoryImpl(
          remoteDataSource: ModemFirmwareRemoteDataSource(client: remoteMock),
          localFirmwareDataSource: ModemLocalFirmwareDataSource(
            rawClient: localMock,
            sessionIdProvider: ({bool forceRenew = false}) async => 'CGISID',
          ),
          localStorage: ModemFirmwareLocalStorage(sharedPreferences: prefs),
          cacheStorage: cacheStorage,
          backgroundBridge: bridge,
        );

        // 1. Download-once: returns cached readyToInstall immediately without remote HTTP calls
        final dlEvents = await repo.downloadFirmware(update: update).toList();
        expect(remoteCalls, 0);
        expect(dlEvents.last.stage, FirmwareInstallStage.readyToInstall);

        // 2. Install blocked when battery is 42% even though charger is connected (status: 1)
        await expectLater(
          repo.installCachedFirmware(update: update, identity: sampleIdentity).drain<void>(),
          throwsA(
            predicate((e) => e.toString().contains('45%')),
          ),
        );
        expect(uploadCalls, 0);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('ModemFirmwareRepositoryImpl binds and unbinds modem Wi-Fi and clears stale state around install', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_repo_bind_');
      try {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final payload = List<int>.generate(256, (i) => i % 256);
        final payloadSha = sha256.convert(payload).toString();
        final update = makeUpdate(
          releaseId: 10,
          fileSize: payload.length,
          fileSha256: payloadSha,
        );

        final cacheStorage = ModemFirmwareCacheStorage(
          baseDirProvider: () async => tempDir,
        );
        final target = await cacheStorage.targetFileFor(update);
        await target.writeAsBytes(payload);

        final apiMethods = <String>[];
        final localMock = MockClient((request) async {
          if (request.url.path == '/api.cgi') {
            final method = request.url.queryParameters['method'] ?? '';
            apiMethods.add(method);
            if (method == 'get_bat_info') {
              return http.Response('{"capacity": 80, "status": 0}', 200);
            }
            if (method == 'new_query') {
              return http.Response('{"response": "success"}', 200);
            }
            return http.Response('{}', 200);
          }
          if (request.url.path == '/file.cgi') {
            return http.Response('<upload_status>0</upload_status>', 200);
          }
          return http.Response('{}', 200);
        });

        final bridge = _FakeBackgroundBridge();
        final repo = ModemFirmwareRepositoryImpl(
          remoteDataSource: ModemFirmwareRemoteDataSource(
            client: MockClient((_) async => http.Response('', 500)),
          ),
          localFirmwareDataSource: ModemLocalFirmwareDataSource(
            rawClient: localMock,
            sessionIdProvider: ({bool forceRenew = false}) async => 'CGISID',
          ),
          localStorage: ModemFirmwareLocalStorage(sharedPreferences: prefs),
          cacheStorage: cacheStorage,
          backgroundBridge: bridge,
        );

        final events = await repo
            .installCachedFirmware(update: update, identity: sampleIdentity)
            .toList();

        expect(events.last.stage, FirmwareInstallStage.completed);
        expect(bridge.processBoundToWifi, isTrue);
        expect(bridge.processUnboundFromWifi, isTrue);
        expect(bridge.locksAcquired, isTrue);
        expect(bridge.locksReleased, isTrue);
        expect(apiMethods, contains('clear_failed_state'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('Firmware Telemetry Reporting (/api/agent/modem-firmware/report)', () {
    test('ModemFirmwareStatusReport serializes required and optional fields accurately', () {
      const successReport = ModemFirmwareStatusReport(
        releaseId: 12,
        status: ModemFirmwareReportStatus.flashedSuccess,
        sourceHost: 'test.sam4g.com',
        modemImei: '352060-98-344405-8',
        modemSn: 'M561025610009192',
        modemModel: 'M56',
        fromVersion: 'Mobile.Router.B15',
        toVersion: 'Mobile.Router.B19',
        androidVersion: '17',
        androidSdk: 37,
        appVersion: '1.0.5',
        durationSeconds: 42,
        errorCode: 'ignored_on_success',
        errorMessage: 'ignored_on_success',
      );

      final successPayload = successReport.toApiPayload();
      expect(successPayload['release_id'], 12);
      expect(successPayload['status'], 'flashed_success');
      expect(successPayload['modem_imei'], '352060983444058');
      expect(successPayload['modem_sn'], 'M561025610009192');
      expect(successPayload['modem_model'], 'M56');
      expect(successPayload['from_version'], 'Mobile.Router.B15');
      expect(successPayload['to_version'], 'Mobile.Router.B19');
      expect(successPayload['android_version'], '17');
      expect(successPayload['android_sdk'], 37);
      expect(successPayload['app_version'], '1.0.5');
      expect(successPayload['duration_seconds'], 42);
      expect(successPayload.containsKey('error_code'), isFalse);
      expect(successPayload.containsKey('error_message'), isFalse);

      const failedReport = ModemFirmwareStatusReport(
        releaseId: 12,
        status: ModemFirmwareReportStatus.failed,
        modemImei: 'N/A',
        durationSeconds: 18,
        errorCode: 'network_error',
        errorMessage: 'Connection closed',
      );

      final failedPayload = failedReport.toApiPayload();
      expect(failedPayload['release_id'], 12);
      expect(failedPayload['status'], 'failed');
      expect(failedPayload.containsKey('modem_imei'), isFalse);
      expect(failedPayload['error_code'], 'network_error');
      expect(failedPayload['error_message'], 'Connection closed');
    });

    test('sendTelemetryReport signs /report path, handles 201 Created, 401 clock skew, 422 drop, and 5xx retry', () async {
      int attempts = 0;
      final serverDate = HttpDate.format(DateTime.utc(2026, 11, 30, 20, 0, 0));
      final expectedTs =
          (DateTime.utc(2026, 11, 30, 20, 0, 0).millisecondsSinceEpoch ~/ 1000)
              .toString();

      final mockClient = MockClient((request) async {
        attempts++;
        expect(request.method, 'POST');
        expect(request.url.toString(), 'https://test.sam4g.com/api/agent/modem-firmware/report');
        expect(request.headers['Content-Type'], startsWith('application/json'));

        final ts = request.headers['X-Timestamp']!;
        final nonce = request.headers['X-Request-Nonce']!;
        final expectedSig = Hmac(
          sha256,
          utf8.encode('linkary_mobile_firmware_secure_salt_2026'),
        ).convert(utf8.encode('$ts:$nonce:/api/agent/modem-firmware/report')).toString();
        expect(request.headers['X-App-Signature'], expectedSig);

        if (attempts == 1) {
          return http.Response(
            '{"success":false}',
            401,
            headers: {'date': serverDate, 'content-type': 'application/json'},
          );
        }
        if (attempts == 2) {
          expect(ts, expectedTs);
          return http.Response(
            '{"success":true,"data":{"log_id":1,"release_id":5,"status":"flashed_success"}}',
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        if (attempts == 3) {
          return http.Response('{"success":false}', 422);
        }
        return http.Response('{"success":false}', 503);
      });

      final ds = ModemFirmwareRemoteDataSource(
        client: mockClient,
        checkEndpoints: const ['https://test.sam4g.com/api/agent/modem-firmware/check'],
      );

      final res1 = await ds.sendTelemetryReport(
        {'release_id': 5, 'status': 'flashed_success'},
        sourceHost: 'test.sam4g.com',
      );
      expect(res1, FirmwareReportDeliveryStatus.delivered);
      expect(attempts, 2);

      final res2 = await ds.sendTelemetryReport(
        {'release_id': 5, 'status': 'started'},
        sourceHost: 'test.sam4g.com',
      );
      expect(res2, FirmwareReportDeliveryStatus.dropPermanent);

      final res3 = await ds.sendTelemetryReport(
        {'release_id': 5, 'status': 'downloaded'},
        sourceHost: 'test.sam4g.com',
      );
      expect(res3, FirmwareReportDeliveryStatus.retryLater);
    });

    test('ModemFirmwareRepositoryImpl queues failed telemetry offline and flushes when connectivity returns', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final localStorage = ModemFirmwareLocalStorage(sharedPreferences: prefs);

      bool online = false;
      final sentBodies = <Map<String, dynamic>>[];

      final mockClient = MockClient((request) async {
        if (!online) {
          throw const SocketException('Modem rebooting / offline');
        }
        sentBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          '{"success":true,"data":{"log_id":9,"release_id":7,"status":"flashed_success"}}',
          201,
        );
      });

      final repo = ModemFirmwareRepositoryImpl(
        remoteDataSource: ModemFirmwareRemoteDataSource(
          client: mockClient,
          checkEndpoints: const ['https://sam4g.com/api/agent/modem-firmware/check'],
        ),
        localFirmwareDataSource: ModemLocalFirmwareDataSource(
          rawClient: MockClient((_) async => http.Response('{}', 200)),
          sessionIdProvider: ({bool forceRenew = false}) async => 'SID',
        ),
        localStorage: localStorage,
        cacheStorage: ModemFirmwareCacheStorage(),
        backgroundBridge: _FakeBackgroundBridge(),
      );

      // While offline: must not throw, queues report in SharedPreferences
      await repo.reportFirmwareStatus(
        const ModemFirmwareStatusReport(
          releaseId: 7,
          status: ModemFirmwareReportStatus.flashedSuccess,
          sourceHost: 'sam4g.com',
          modemImei: '352060983444058',
          durationSeconds: 55,
        ),
      );

      expect((await localStorage.getPendingReports()).length, 1);
      expect(sentBodies, isEmpty);

      // Connectivity returns -> flush delivers queued report and clears queue
      online = true;
      await repo.flushPendingReports();

      expect(sentBodies.length, 1);
      expect(sentBodies.first['release_id'], 7);
      expect(sentBodies.first['status'], 'flashed_success');
      expect(sentBodies.first['modem_imei'], '352060983444058');
      expect(await localStorage.getPendingReports(), isEmpty);
    });
  });
}
