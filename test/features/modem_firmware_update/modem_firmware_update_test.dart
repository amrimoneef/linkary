import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linkary/features/modem_firmware_update/domain/entities/modem_firmware_update_entity.dart';
import 'package:linkary/features/modem_firmware_update/domain/repositories/modem_firmware_repository.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/check_modem_firmware_update_usecase.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_firmware_local_storage.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_firmware_remote_data_source.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/data_sources/modem_local_firmware_data_source.dart';
import 'package:linkary/features/modem_firmware_update/infrastructure/models/modem_firmware_update_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeModemFirmwareRepository implements ModemFirmwareRepository {
  final ModemDeviceIdentity identity;
  final ModemFirmwareUpdateEntity? update;
  bool snoozed;

  _FakeModemFirmwareRepository({
    required this.identity,
    this.update,
    this.snoozed = false,
  });

  @override
  Future<ModemDeviceIdentity> getModemIdentity() async => identity;

  @override
  Future<ModemFirmwareUpdateEntity?> checkAvailableUpdate({
    required String androidVersion,
    required int androidSdk,
    required ModemDeviceIdentity modemIdentity,
    required String appVersion,
  }) async =>
      update;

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
  Stream<FirmwareUpdateProgress> downloadAndInstallFirmware({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
  }) =>
      const Stream.empty();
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
  });

  group('ModemLocalFirmwareDataSource', () {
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

    test('uploads firmware in 1MB chunks with total size in first Content-Type header', () async {
      final tempDir = await Directory.systemTemp.createTemp('fw_test_');
      try {
        const totalSize = 1024 * 1024 + 512; // 1MB + 512B => 2 chunks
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
        expect(capturedSizes, [1024 * 1024, 512]);
        expect(capturedHeaders[0]['Content-Type'], 'application/octet-stream, $totalSize');
        expect(capturedHeaders[1]['Content-Type'], 'application/octet-stream');
        expect(capturedHeaders[0]['Cookie'], 'CGISID=TEST_CGISID');
        expect(progressValues.last, 1.0);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('CheckModemFirmwareUpdateUseCase', () {
    test('respects snooze for automatic checks and ignores snooze when ignoreSnooze=true', () async {
      const update = ModemFirmwareUpdateEntity(
        releaseId: 3,
        title: 'تحديث',
        message: 'رسالة',
        targetAndroidVersion: '17',
        modemModel: 'M56',
        targetModemVersion: 'Mobile.Router.B19',
        currentModemVersion: 'Mobile.Router.B15',
        downloadUrl: 'https://sam4g.com/api/agent/modem-firmware/download/3',
        fileName: 'fw.bin',
        fileSize: 1024,
        fileSha256: '',
        isMandatory: false,
        remindAfterHours: 24,
        sourceHost: 'sam4g.com',
      );

      final repo = _FakeModemFirmwareRepository(
        identity: sampleIdentity,
        update: update,
        snoozed: true,
      );
      final useCase = CheckModemFirmwareUpdateUseCase(repository: repo);

      final autoResult = await useCase.execute(
        androidVersion: '17',
        androidSdk: 37,
        appVersion: '1.0.4+13',
        ignoreSnooze: false,
      );
      expect(autoResult.isSnoozed, isTrue);

      final manualResult = await useCase.execute(
        androidVersion: '17',
        androidSdk: 37,
        appVersion: '1.0.4+13',
        ignoreSnooze: true,
      );
      expect(manualResult.isSnoozed, isFalse);
    });
  });
}
