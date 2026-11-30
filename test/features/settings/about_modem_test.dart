import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linkary/core/widgets/spinning_icon.dart';
import 'package:linkary/features/modem_firmware_update/domain/repositories/modem_firmware_repository.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/check_modem_firmware_update_usecase.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/download_modem_firmware_usecase.dart';
import 'package:linkary/features/modem_firmware_update/domain/usecases/install_modem_firmware_usecase.dart';
import 'package:linkary/features/modem_firmware_update/presentation/controllers/modem_firmware_controller.dart';
import 'package:linkary/features/settings/domain/entities/modem_info_entity.dart';
import 'package:linkary/features/settings/domain/entities/wifi_settings_entity.dart';
import 'package:linkary/features/settings/domain/repositories/settings_repository.dart';
import 'package:linkary/features/settings/domain/usecases/get_modem_info_usecase.dart';
import 'package:linkary/features/settings/infrastructure/data_sources/settings_remote_data_source.dart';
import 'package:linkary/features/settings/infrastructure/models/modem_info_model.dart';
import 'package:linkary/features/settings/presentation/controllers/about_modem_controller.dart';
import 'package:linkary/features/settings/presentation/pages/about_modem_page.dart';

class _FakeSettingsRepository implements SettingsRepository {
  final ModemInfoEntity modemInfo;

  _FakeSettingsRepository(this.modemInfo);

  @override
  Future<ModemInfoEntity> getModemInfo() async => modemInfo;

  @override
  Future<bool> changeAdminPassword(String newPassword) async => true;

  @override
  Future<WifiSettingsEntity> getWifiSettings() {
    throw UnimplementedError();
  }

  @override
  Future<bool> saveWifiSettings(
    String ssid,
    String password,
    bool isWifiEnabled,
    bool isBroadcastEnabled,
    int maxClients,
    String channel,
    String encryption,
  ) {
    throw UnimplementedError();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleInfo = ModemInfoEntity(
    imei: '352060983444058',
    serialNumber: 'M561025610009192',
    modelCode: 'M56',
    imsi: '421100102493692',
    swVersion: 'Mobile.Router.B15',
    hwVersion: 'Mobile.Router.H02',
    deviceType: 'mifi',
    platform: 'ASR',
    domain: 'mobile.router',
    networkName: 'SAM4G',
    networkType: '4G',
    ipv4Ip: '192.168.8.1',
    phoneNumber: '101002033',
    batteryCapacity: 82,
    isCharging: false,
    isDataConnected: true,
  );

  group('ModemInfoModel & Entity', () {
    test('parses valid API payloads and cleans placeholder IMEI values', () {
      final valid = ModemInfoModel.fromApiResponses(
        deviceJson: {
          'result': 0,
          'sn': 'M561025610009192',
          'IMEI': '352060983444058',
          'IMSI': '421100102493692',
          'domain': 'mobile.router',
          'device_type': 'mifi',
          'platform': 'ASR',
        },
        versionJson: {
          'sw_ver': 'Mobile.Router.B15',
          'hw_ver': 'Mobile.Router.H02',
        },
        batteryCapacity: 78,
        isDataConnected: true,
      );

      expect(valid.imei, '352060983444058');
      expect(valid.serialNumber, 'M561025610009192');
      expect(valid.modelCode, 'M56');
      expect(valid.imsi, '421100102493692');
      expect(valid.swVersion, 'Mobile.Router.B15');
      expect(valid.hwVersion, 'Mobile.Router.H02');
      expect(valid.formattedDeviceType, 'MiFi');
      expect(valid.platform, 'ASR');
      expect(valid.domain, 'mobile.router');
      expect(valid.batteryCapacity, 78);

      final invalidImei = ModemInfoModel.fromApiResponses(
        deviceJson: {
          'sn': 'M561025610009192',
          'IMEI': 'N/A',
          'IMSI': 'unknown',
        },
        versionJson: {'sw_ver': 'Mobile.Router.B15'},
      );
      expect(invalidImei.imei, isEmpty);
      expect(invalidImei.hasImei, isFalse);
      expect(invalidImei.imsi, isEmpty);
    });

    test('buildShareableSummary formats key modem details', () {
      final summary = sampleInfo.buildShareableSummary();
      expect(summary, contains('الموديل: M56'));
      expect(summary, contains('IMEI: 352060983444058'));
      expect(summary, contains('S/N): M561025610009192'));
      expect(summary, contains('إصدار السوفتوير: Mobile.Router.B15'));
      expect(summary, contains('192.168.8.1'));
    });
  });

  group('SettingsRemoteDataSourceImpl.fetchModemInfo', () {
    test('fetches get_device_info & get_ww_version with CGISID and throws on session expiry', () async {
      final requestedMethods = <String>[];
      final client = MockClient((request) async {
        expect(request.headers['Cookie'], 'CGISID=SID_123');
        final method = request.url.queryParameters['method'] ?? '';
        requestedMethods.add(method);

        if (method == 'get_device_info') {
          return http.Response(
            '{"result":0,"sn":"M561025610009192","IMEI":"352060983444058","IMSI":"421100102493692","domain":"mobile.router","device_type":"mifi","platform":"ASR"}',
            200,
          );
        }
        if (method == 'get_ww_version') {
          return http.Response(
            '{"sw_ver":"Mobile.Router.B15","hw_ver":"H02"}',
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final ds = SettingsRemoteDataSourceImpl(
        client: client,
        sessionIdProvider: () => 'SID_123',
      );

      final info = await ds.fetchModemInfo();
      expect(requestedMethods, containsAll(['get_device_info', 'get_ww_version']));
      expect(info.imei, '352060983444058');
      expect(info.swVersion, 'Mobile.Router.B15');

      final expiredClient = MockClient((_) async {
        return http.Response('{"system_err":"session no exist"}', 200);
      });
      final expiredDs = SettingsRemoteDataSourceImpl(
        client: expiredClient,
        sessionIdProvider: () => 'SID_123',
      );

      await expectLater(
        expiredDs.fetchModemInfo(),
        throwsA(predicate((e) => e.toString().contains('SESSION_EXPIRED'))),
      );
    });
  });

  group('AboutModemPage Widget', () {
    setUp(() {
      Get.testMode = true;
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      Get.reset();
    });

    Future<void> pumpAboutModem(
      WidgetTester tester, {
      required ThemeData theme,
      required AboutModemController controller,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: AboutModemPage(controllerOverride: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('renders modem info in light and dark modes and copies IMEI on tap', (tester) async {
      String? copiedToClipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>;
          copiedToClipboard = args['text'] as String?;
        }
        return null;
      });

      final controller = AboutModemController(
        getModemInfoUseCase: GetModemInfoUseCase(
          _FakeSettingsRepository(sampleInfo),
        ),
      );
      controller.onInit();

      // Light mode render + IMEI copy interaction
      await pumpAboutModem(
        tester,
        theme: ThemeData.light(),
        controller: controller,
      );

      expect(find.text('حول المودم'), findsOneWidget);
      expect(find.text('352060983444058'), findsOneWidget);
      expect(find.text('M561025610009192'), findsOneWidget);
      expect(find.text('Mobile.Router.B15'), findsOneWidget);
      expect(find.byKey(const Key('copy_imei_button')), findsOneWidget);
      expect(find.text('تم النسخ'), findsNothing);

      await tester.tap(find.byKey(const Key('copy_imei_button')));
      await tester.pump();

      expect(copiedToClipboard, '352060983444058');
      expect(find.text('تم النسخ'), findsOneWidget);

      // Advance past 2s reset timer so no pending timers remain
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('تم النسخ'), findsNothing);

      // Dark mode render check
      await pumpAboutModem(
        tester,
        theme: ThemeData.dark(),
        controller: controller,
      );

      expect(find.text('352060983444058'), findsOneWidget);
      expect(find.text('نسخ جميع معلومات المودم'), findsOneWidget);

      controller.onClose();
    });

    testWidgets('AboutModemPage shows spinning icon and checking label while isChecking is true', (tester) async {
      final firmwareController = _StubModemFirmwareController();
      Get.put<ModemFirmwareController>(firmwareController);

      final controller = AboutModemController(
        getModemInfoUseCase: GetModemInfoUseCase(
          _FakeSettingsRepository(sampleInfo),
        ),
      );
      controller.onInit();

      await pumpAboutModem(
        tester,
        theme: ThemeData.dark(),
        controller: controller,
      );

      expect(find.text('فحص تحديثات المودم'), findsOneWidget);
      expect(find.text('جاري الفحص....'), findsNothing);
      final idleSpin = tester.widget<SpinningIcon>(find.byType(SpinningIcon));
      expect(idleSpin.isSpinning, isFalse);

      await tester.tap(find.byKey(const Key('check_modem_update_button')));
      await tester.pump();
      expect(firmwareController.checkCalls, 1);

      firmwareController.isChecking.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('جاري الفحص....'), findsOneWidget);
      expect(find.text('فحص تحديثات المودم'), findsNothing);
      final activeSpin = tester.widget<SpinningIcon>(find.byType(SpinningIcon));
      expect(activeSpin.isSpinning, isTrue);

      final transition = tester.widget<RotationTransition>(
        find.descendant(
          of: find.byType(SpinningIcon),
          matching: find.byType(RotationTransition),
        ),
      );
      expect(transition.turns.value, greaterThan(0.0));

      firmwareController.isChecking.value = false;
      await tester.pumpAndSettle();

      expect(find.text('فحص تحديثات المودم'), findsOneWidget);
      expect(find.text('جاري الفحص....'), findsNothing);
      final stoppedSpin = tester.widget<SpinningIcon>(find.byType(SpinningIcon));
      expect(stoppedSpin.isSpinning, isFalse);

      controller.onClose();
    });
  });

  group('SpinningIcon Widget', () {
    testWidgets('rotates while isSpinning is true and resets when stopped', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SpinningIcon(
                isSpinning: true,
                child: Icon(Icons.refresh),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 250));

      final spinningTransition = tester.widget<RotationTransition>(
        find.descendant(
          of: find.byType(SpinningIcon),
          matching: find.byType(RotationTransition),
        ),
      );
      expect(spinningTransition.turns.value, greaterThan(0.0));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SpinningIcon(
                isSpinning: false,
                child: Icon(Icons.refresh),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final stoppedTransition = tester.widget<RotationTransition>(
        find.descendant(
          of: find.byType(SpinningIcon),
          matching: find.byType(RotationTransition),
        ),
      );
      expect(stoppedTransition.turns.value, 0.0);
    });
  });
}

class _NoopModemFirmwareRepository implements ModemFirmwareRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubModemFirmwareController extends ModemFirmwareController {
  int checkCalls = 0;

  _StubModemFirmwareController()
      : super(
          checkUpdateUseCase: CheckModemFirmwareUpdateUseCase(
            repository: _NoopModemFirmwareRepository(),
          ),
          downloadFirmwareUseCase: DownloadModemFirmwareUseCase(
            repository: _NoopModemFirmwareRepository(),
          ),
          installFirmwareUseCase: InstallModemFirmwareUseCase(
            repository: _NoopModemFirmwareRepository(),
          ),
          repository: _NoopModemFirmwareRepository(),
        );

  @override
  Future<void> checkForUpdate({bool isManual = false}) async {
    checkCalls++;
  }
}
