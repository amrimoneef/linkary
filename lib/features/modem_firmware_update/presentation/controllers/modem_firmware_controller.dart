import 'dart:async';
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../core/widgets/custom_snackbar.dart';
import '../../../quick_tools_and_widgets/infrastructure/services/quick_notification_service.dart';
import '../../../settings/presentation/pages/reboot_countdown_page.dart';
import '../../domain/entities/modem_firmware_update_entity.dart';
import '../../domain/repositories/modem_firmware_repository.dart';
import '../../domain/usecases/check_modem_firmware_update_usecase.dart';
import '../../domain/usecases/download_modem_firmware_usecase.dart';
import '../../domain/usecases/install_modem_firmware_usecase.dart';
import '../../infrastructure/services/firmware_background_download_bridge.dart';
import '../widgets/modem_firmware_update_dialog.dart';

class ModemFirmwareController extends GetxController {
  final CheckModemFirmwareUpdateUseCase checkUpdateUseCase;
  final DownloadModemFirmwareUseCase downloadFirmwareUseCase;
  final InstallModemFirmwareUseCase installFirmwareUseCase;
  final ModemFirmwareRepository repository;
  final DeviceInfoPlugin deviceInfoPlugin;
  final QuickNotificationService _quickNotificationService;
  final FirmwareBackgroundDownloadBridge _backgroundBridge;

  ModemFirmwareController({
    required this.checkUpdateUseCase,
    required this.downloadFirmwareUseCase,
    required this.installFirmwareUseCase,
    required this.repository,
    DeviceInfoPlugin? deviceInfoPlugin,
    QuickNotificationService? quickNotificationService,
    FirmwareBackgroundDownloadBridge? backgroundBridge,
  })  : deviceInfoPlugin = deviceInfoPlugin ?? DeviceInfoPlugin(),
        _quickNotificationService =
            quickNotificationService ?? QuickNotificationService(),
        _backgroundBridge =
            backgroundBridge ?? FirmwareBackgroundDownloadBridge();

  final RxBool isChecking = false.obs;
  final RxBool isRefreshingBattery = false.obs;
  final RxBool isFileCachedAndVerified = false.obs;
  final RxBool isHotspotActiveOnPhone = false.obs;
  final RxInt wifiTxLinkSpeedMbps = (-1).obs;

  final Rx<FirmwareInstallStage> installStage = FirmwareInstallStage.idle.obs;
  final RxDouble progress = 0.0.obs;
  final RxInt receivedBytes = 0.obs;
  final RxInt totalBytes = 0.obs;
  final RxInt speedBytesPerSec = 0.obs;
  final RxString statusMessage = ''.obs;
  final RxnString errorMessage = RxnString();

  final Rxn<ModemFirmwareUpdateEntity> availableUpdate = Rxn<ModemFirmwareUpdateEntity>();
  final Rxn<ModemDeviceIdentity> modemIdentity = Rxn<ModemDeviceIdentity>();

  StreamSubscription<FirmwareUpdateProgress>? _downloadSubscription;
  StreamSubscription<FirmwareUpdateProgress>? _installSubscription;
  AppLifecycleListener? _lifecycleListener;
  bool _hasCheckedOnStartup = false;
  bool _failedDuringInstall = false;
  bool _openingFromNotification = false;

  String _cachedAndroidVersion = '';
  int _cachedAndroidSdk = 0;
  String _cachedAppVersion = '';
  DateTime? _downloadStartTime;
  DateTime? _installStartTime;
  int? _startedReportedReleaseId;
  int? _downloadedReportedReleaseId;
  bool _terminalReportSentForInstall = false;

  @override
  void onInit() {
    super.onInit();
    _quickNotificationService.setFirmwareUpdateListener(openFromNotification);
    FirmwareBackgroundDownloadBridge.registerNotificationTapCallback(
      openFromNotification,
    );
    try {
      _lifecycleListener = AppLifecycleListener(
        onResume: _checkPendingNotificationOnResume,
      );
    } catch (_) {}
  }

  Future<void> _checkPendingNotificationOnResume() async {
    final pending = await _consumePendingNotificationTap();
    if (pending) {
      await openFromNotification();
    }
  }

  Future<bool> _consumePendingNotificationTap() async {
    final nativePending =
        await _quickNotificationService.consumePendingFirmwareUpdateAction();
    final localPending = await _backgroundBridge.consumePendingLocalLaunchTap();
    return nativePending || localPending;
  }

  Future<void> openFromNotification() async {
    if (_openingFromNotification) return;
    _openingFromNotification = true;
    try {
      if (isDownloading || isInstalling) {
        if (availableUpdate.value != null && Get.isDialogOpen != true) {
          await ModemFirmwareUpdateDialog.show(this);
        }
        return;
      }

      if (availableUpdate.value != null) {
        final cached =
            await repository.getCachedVerifiedFirmware(availableUpdate.value!);
        if (cached != null) {
          isFileCachedAndVerified.value = true;
          installStage.value = FirmwareInstallStage.readyToInstall;
          totalBytes.value = availableUpdate.value!.fileSize;
          await Future.wait([
            refreshBatteryStatus(),
            refreshWifiDiagnostics(),
          ]);
          if (Get.isDialogOpen != true) {
            await ModemFirmwareUpdateDialog.show(this);
          }
          return;
        }
      }

      await checkForUpdate(isManual: true);
    } finally {
      _openingFromNotification = false;
    }
  }

  bool get isDownloading => installStage.value == FirmwareInstallStage.downloading;

  bool get isInstalling =>
      installStage.value == FirmwareInstallStage.verifying ||
      installStage.value == FirmwareInstallStage.uploadingToModem ||
      installStage.value == FirmwareInstallStage.flashing ||
      installStage.value == FirmwareInstallStage.rebooting;

  bool get isUpdating => isDownloading || isInstalling;

  Future<void> checkOnStartup() async {
    final pendingTap = await _consumePendingNotificationTap();
    if (pendingTap) {
      _hasCheckedOnStartup = true;
      await openFromNotification();
      return;
    }
    if (_hasCheckedOnStartup) return;
    _hasCheckedOnStartup = true;
    await checkForUpdate(isManual: false);
  }

  Future<void> checkForUpdate({bool isManual = false}) async {
    // إذا كان التنزيل مستمراً بالخلفية وضغط المستخدم "تحديث المودم" نعيد فتح نافذة المتابعة فوراً
    if (isDownloading || isInstalling) {
      if (isManual && availableUpdate.value != null) {
        await ModemFirmwareUpdateDialog.show(this);
      }
      return;
    }

    if (isChecking.value) return;

    if (!Platform.isAndroid && !isManual) {
      return;
    }

    isChecking.value = true;
    errorMessage.value = null;

    try {
      String androidVersion = '';
      int androidSdk = 0;

      if (Platform.isAndroid) {
        final androidInfo = await deviceInfoPlugin.androidInfo;
        androidVersion = androidInfo.version.release.trim();
        androidSdk = androidInfo.version.sdkInt;
      } else {
        if (isManual) {
          CustomSnackbar.showInfo(
            'فحص التحديثات',
            'ميزة التحديث التلقائي حسب إصدار الأندرويد مخصصة لأجهزة الأندرويد.',
          );
        }
        return;
      }

      String appVersion = '';
      try {
        final pkg = await PackageInfo.fromPlatform();
        appVersion = '${pkg.version}+${pkg.buildNumber}';
      } catch (_) {}

      _cachedAndroidVersion = androidVersion;
      _cachedAndroidSdk = androidSdk;
      _cachedAppVersion = appVersion;

      unawaited(repository.flushPendingReports());

      final result = await checkUpdateUseCase.execute(
        androidVersion: androidVersion,
        androidSdk: androidSdk,
        appVersion: appVersion,
        ignoreSnooze: isManual,
      );

      modemIdentity.value = result.identity;

      if (result.update == null) {
        availableUpdate.value = null;
        isFileCachedAndVerified.value = false;
        if (isManual) {
          CustomSnackbar.showSuccess(
            'المودم محدث',
            'يعمل المودم حالياً على أحدث إصدار متوافق (${result.identity.swVersion}).',
          );
        }
        return;
      }

      availableUpdate.value = result.update;
      isFileCachedAndVerified.value = result.isDownloadedAndReady;
      totalBytes.value = result.update!.fileSize;

      if (!isManual && result.isSnoozed && !result.update!.isMandatory) {
        return;
      }

      if (result.isDownloadedAndReady) {
        installStage.value = FirmwareInstallStage.readyToInstall;
        progress.value = 1.0;
        receivedBytes.value = result.update!.fileSize;
        totalBytes.value = result.update!.fileSize;
        await Future.wait([
          refreshBatteryStatus(),
          refreshWifiDiagnostics(),
        ]);
      } else {
        final nativeStatus = await _backgroundBridge.getNativeDownloadStatus();
        final isSameRelease =
            (nativeStatus['releaseId'] as num?)?.toInt() == result.update!.releaseId;
        final statusStr = (nativeStatus['status'] ?? '').toString();
        final isJobActive = nativeStatus['isJobActive'] == true;

        if (isSameRelease &&
            isJobActive &&
            (statusStr == 'downloading' || statusStr == 'verifying')) {
          _attachToOngoingNativeDownload(result.update!, nativeStatus);
        } else {
          installStage.value = FirmwareInstallStage.idle;
          progress.value = 0.0;
          receivedBytes.value = 0;
        }
      }

      if (installStage.value != FirmwareInstallStage.downloading &&
          installStage.value != FirmwareInstallStage.verifying) {
        speedBytesPerSec.value = 0;
        statusMessage.value = '';
        errorMessage.value = null;
        _failedDuringInstall = false;
      }

      isChecking.value = false;
      await ModemFirmwareUpdateDialog.show(this);
    } catch (e) {
      debugPrint('ℹ️ [ModemFirmware] Update check skipped/failed: $e');
      if (isManual) {
        CustomSnackbar.showError(
          'تعذر فحص التحديثات',
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      isChecking.value = false;
    }
  }

  Future<void> refreshBatteryStatus() async {
    final current = modemIdentity.value;
    if (current == null || isRefreshingBattery.value) return;

    isRefreshingBattery.value = true;
    try {
      final batFuture = repository.refreshBatteryStatus(current);
      final wifiFuture = refreshWifiDiagnostics();
      final updated = await batFuture;
      await wifiFuture;
      modemIdentity.value = updated;
    } catch (_) {
      // في حالة الفشل هنا نُبقي الحالة الحالية ويتم التحقق الصارم مجدداً عند الضغط على التثبيت
    } finally {
      isRefreshingBattery.value = false;
    }
  }

  Future<void> refreshWifiDiagnostics() async {
    try {
      final diag = await _backgroundBridge.getModemWifiDiagnostics();
      if (diag.isEmpty) return;
      isHotspotActiveOnPhone.value = diag['isHotspotEnabled'] == true;
      wifiTxLinkSpeedMbps.value =
          (diag['txLinkSpeedMbps'] as num?)?.toInt() ?? -1;
    } catch (_) {}
  }

  Future<void> remindLater() async {
    final update = availableUpdate.value;
    if (update != null && !update.isMandatory) {
      await repository.snoozeRelease(update.snoozeKey, update.remindAfterHours);
    }
    if (Get.isDialogOpen == true) {
      Get.back();
    }
  }

  void hideToBackground() {
    if (Get.isDialogOpen == true) {
      Get.back();
    }
    CustomSnackbar.showInfo(
      'التنزيل مستمر في الخلفية',
      'يمكنك متابعة استخدام الهاتف أو إطفاء الشاشة، وسيصلك إشعار فور جاهزية التحديث.',
    );
  }

  Future<void> _ensureDeviceEnvMetadata() async {
    if (_cachedAndroidVersion.isEmpty && Platform.isAndroid) {
      try {
        final info = await deviceInfoPlugin.androidInfo;
        _cachedAndroidVersion = info.version.release.trim();
        _cachedAndroidSdk = info.version.sdkInt;
      } catch (_) {}
    }
    if (_cachedAppVersion.isEmpty) {
      try {
        final pkg = await PackageInfo.fromPlatform();
        _cachedAppVersion = '${pkg.version}+${pkg.buildNumber}';
      } catch (_) {}
    }
  }

  void _emitTelemetryReport({
    required ModemFirmwareUpdateEntity update,
    required ModemFirmwareReportStatus status,
    int? durationSeconds,
    String? errorCode,
    String? errorMessage,
  }) {
    final identity = modemIdentity.value;
    unawaited(() async {
      await _ensureDeviceEnvMetadata();
      await repository.reportFirmwareStatus(
        ModemFirmwareStatusReport(
          releaseId: update.releaseId,
          status: status,
          sourceHost: update.sourceHost,
          modemImei: identity?.imei ?? '',
          modemSn: identity?.serialNumber ?? '',
          modemModel: (identity?.modelCode.isNotEmpty ?? false)
              ? identity!.modelCode
              : update.modemModel,
          fromVersion: (identity?.swVersion.isNotEmpty ?? false)
              ? identity!.swVersion
              : update.currentModemVersion,
          toVersion: update.targetModemVersion,
          androidVersion: _cachedAndroidVersion,
          androidSdk: _cachedAndroidSdk,
          appVersion: _cachedAppVersion,
          durationSeconds: durationSeconds,
          errorCode: errorCode,
          errorMessage: errorMessage,
        ),
      );
    }());
  }

  String _classifyTelemetryError(Object error) {
    if (error is TimeoutException) return 'timeout';
    final msg = error.toString().toLowerCase();
    if (msg.contains('timeout') || msg.contains('انتهى وقت')) return 'timeout';
    if (msg.contains('sha-256') || msg.contains('sha256') || msg.contains('البصمة')) {
      return 'sha256_mismatch';
    }
    if (msg.contains('45%') || msg.contains('بطارية')) return 'low_battery';
    if (msg.contains('nginx basic auth')) return 'nginx_basic_auth';
    if (msg.contains('401') || msg.contains('التحقق الأمني') || msg.contains('توقيع')) {
      return 'signature_error';
    }
    if (msg.contains('session') || msg.contains('جلسة')) return 'session_expired';
    if (msg.contains('connection closed') ||
        msg.contains('انقطع الاتصال') ||
        msg.contains('socket') ||
        msg.contains('اتصال')) {
      return 'network_error';
    }
    if (msg.contains('فشل المودم') || msg.contains('تثبيت')) {
      return 'modem_flash_failed';
    }
    return 'unknown_error';
  }

  void _attachToOngoingNativeDownload(
    ModemFirmwareUpdateEntity update,
    Map<String, dynamic> nativeStatus,
  ) {
    _downloadSubscription?.cancel();
    _failedDuringInstall = false;
    _downloadStartTime ??= DateTime.now();
    errorMessage.value = null;
    installStage.value = (nativeStatus['status'] == 'verifying')
        ? FirmwareInstallStage.verifying
        : FirmwareInstallStage.downloading;
    progress.value = (nativeStatus['progress'] as num?)?.toDouble() ?? 0.0;
    receivedBytes.value = (nativeStatus['receivedBytes'] as num?)?.toInt() ?? 0;
    final natTotal = (nativeStatus['totalBytes'] as num?)?.toInt() ?? 0;
    totalBytes.value = natTotal > 0 ? natTotal : update.fileSize;
    speedBytesPerSec.value = (nativeStatus['speedBytesPerSec'] as num?)?.toInt() ?? 0;
    statusMessage.value = 'جاري متابعة التنزيل في الخلفية...';

    _downloadSubscription = _backgroundBridge.watchUidtEvents().listen(
      (event) async {
        installStage.value = event.stage;
        progress.value = event.progress;
        receivedBytes.value = event.receivedBytes;
        if (event.totalBytes > 0) totalBytes.value = event.totalBytes;
        speedBytesPerSec.value = event.speedBytesPerSec;
        statusMessage.value = event.message;

        if (event.stage == FirmwareInstallStage.readyToInstall) {
          isFileCachedAndVerified.value = true;
          if (_downloadedReportedReleaseId != update.releaseId) {
            _downloadedReportedReleaseId = update.releaseId;
            final durationSecs = _downloadStartTime != null
                ? DateTime.now().difference(_downloadStartTime!).inSeconds
                : null;
            _emitTelemetryReport(
              update: update,
              status: ModemFirmwareReportStatus.downloaded,
              durationSeconds: durationSecs,
            );
          }
          await Future.wait([
            refreshBatteryStatus(),
            refreshWifiDiagnostics(),
          ]);
        } else if (event.stage == FirmwareInstallStage.failed) {
          final durationSecs = _downloadStartTime != null
              ? DateTime.now().difference(_downloadStartTime!).inSeconds
              : null;
          _emitTelemetryReport(
            update: update,
            status: ModemFirmwareReportStatus.failed,
            durationSeconds: durationSecs,
            errorCode: _classifyTelemetryError(event.message),
            errorMessage: event.message,
          );
        }
      },
      onError: (Object error) {
        installStage.value = FirmwareInstallStage.failed;
        errorMessage.value = error.toString().replaceFirst('Exception: ', '');
        statusMessage.value = errorMessage.value ?? 'تعذر إكمال تنزيل ملف التحديث.';
        final durationSecs = _downloadStartTime != null
            ? DateTime.now().difference(_downloadStartTime!).inSeconds
            : null;
        _emitTelemetryReport(
          update: update,
          status: ModemFirmwareReportStatus.failed,
          durationSeconds: durationSecs,
          errorCode: _classifyTelemetryError(error),
          errorMessage: errorMessage.value,
        );
      },
      cancelOnError: true,
    );
  }

  Future<void> startDownload() async {
    final update = availableUpdate.value;
    if (update == null || isDownloading || isInstalling) return;

    await _downloadSubscription?.cancel();
    await repository.clearSnooze(update.snoozeKey);
    _failedDuringInstall = false;
    _downloadStartTime = DateTime.now();
    if (_downloadedReportedReleaseId == update.releaseId) {
      _downloadedReportedReleaseId = null;
    }
    _startedReportedReleaseId = update.releaseId;
    _emitTelemetryReport(
      update: update,
      status: ModemFirmwareReportStatus.started,
    );

    errorMessage.value = null;
    progress.value = 0.0;
    receivedBytes.value = 0;
    totalBytes.value = update.fileSize;
    speedBytesPerSec.value = 0;
    installStage.value = FirmwareInstallStage.downloading;
    statusMessage.value = 'جاري بدء تنزيل التحديث...';

    _downloadSubscription = downloadFirmwareUseCase.execute(update: update).listen(
      (event) async {
        installStage.value = event.stage;
        progress.value = event.progress;
        receivedBytes.value = event.receivedBytes;
        if (event.totalBytes > 0) totalBytes.value = event.totalBytes;
        speedBytesPerSec.value = event.speedBytesPerSec;
        statusMessage.value = event.message;

        if (event.stage == FirmwareInstallStage.readyToInstall) {
          isFileCachedAndVerified.value = true;
          if (_downloadedReportedReleaseId != update.releaseId) {
            _downloadedReportedReleaseId = update.releaseId;
            final durationSecs = _downloadStartTime != null
                ? DateTime.now().difference(_downloadStartTime!).inSeconds
                : null;
            _emitTelemetryReport(
              update: update,
              status: ModemFirmwareReportStatus.downloaded,
              durationSeconds: durationSecs,
            );
          }
          await Future.wait([
            refreshBatteryStatus(),
            refreshWifiDiagnostics(),
          ]);
          if (Get.isDialogOpen != true) {
            CustomSnackbar.showSuccess(
              'التحديث جاهز للتثبيت',
              'اكتمل تنزيل ملف تحديث المودم والتحقق من سلامته.',
            );
          }
        } else if (event.stage == FirmwareInstallStage.failed) {
          _failedDuringInstall = false;
          errorMessage.value = event.message;
          final durationSecs = _downloadStartTime != null
              ? DateTime.now().difference(_downloadStartTime!).inSeconds
              : null;
          _emitTelemetryReport(
            update: update,
            status: ModemFirmwareReportStatus.failed,
            durationSeconds: durationSecs,
            errorCode: _classifyTelemetryError(event.message),
            errorMessage: event.message,
          );
        }
      },
      onError: (Object error) {
        _failedDuringInstall = false;
        installStage.value = FirmwareInstallStage.failed;
        errorMessage.value = error.toString().replaceFirst('Exception: ', '');
        statusMessage.value = errorMessage.value ?? 'تعذر إكمال تنزيل ملف التحديث.';
        final durationSecs = _downloadStartTime != null
            ? DateTime.now().difference(_downloadStartTime!).inSeconds
            : null;
        _emitTelemetryReport(
          update: update,
          status: ModemFirmwareReportStatus.failed,
          durationSeconds: durationSecs,
          errorCode: _classifyTelemetryError(error),
          errorMessage: errorMessage.value,
        );
      },
      cancelOnError: true,
    );
  }

  Future<void> cancelDownload() async {
    await _downloadSubscription?.cancel();
    _downloadSubscription = null;
    await downloadFirmwareUseCase.cancel();
    installStage.value = FirmwareInstallStage.idle;
    progress.value = 0.0;
    speedBytesPerSec.value = 0;
    statusMessage.value = '';
    errorMessage.value = null;
  }

  Future<void> startInstall() async {
    final update = availableUpdate.value;
    final identity = modemIdentity.value;
    if (update == null || identity == null || isInstalling || isDownloading) return;

    await _installSubscription?.cancel();
    _failedDuringInstall = true;
    _installStartTime = DateTime.now();
    _terminalReportSentForInstall = false;
    if (_startedReportedReleaseId != update.releaseId) {
      _startedReportedReleaseId = update.releaseId;
      _emitTelemetryReport(
        update: update,
        status: ModemFirmwareReportStatus.started,
      );
    }

    errorMessage.value = null;
    progress.value = 0.0;
    installStage.value = FirmwareInstallStage.verifying;
    statusMessage.value = 'جاري التحقق من البطارية وسلامة الملف...';

    _installSubscription = installFirmwareUseCase
        .execute(update: update, identity: identity)
        .listen(
      (event) {
        installStage.value = event.stage;
        progress.value = event.progress;
        statusMessage.value = event.message;

        if (event.stage == FirmwareInstallStage.completed) {
          if (!_terminalReportSentForInstall) {
            _terminalReportSentForInstall = true;
            final durationSecs = _installStartTime != null
                ? DateTime.now().difference(_installStartTime!).inSeconds
                : null;
            _emitTelemetryReport(
              update: update,
              status: ModemFirmwareReportStatus.flashedSuccess,
              durationSeconds: durationSecs,
            );
          }
          if (Get.isDialogOpen == true) {
            Get.back();
          }
          Get.offAll(() => const RebootCountdownPage());
        }
      },
      onError: (Object error) async {
        _failedDuringInstall = true;
        await refreshBatteryStatus();
        installStage.value = FirmwareInstallStage.failed;
        errorMessage.value = error.toString().replaceFirst('Exception: ', '');
        statusMessage.value = errorMessage.value ?? 'حدث خطأ غير متوقع أثناء التثبيت.';
        if (!_terminalReportSentForInstall) {
          _terminalReportSentForInstall = true;
          final durationSecs = _installStartTime != null
              ? DateTime.now().difference(_installStartTime!).inSeconds
              : null;
          _emitTelemetryReport(
            update: update,
            status: ModemFirmwareReportStatus.failed,
            durationSeconds: durationSecs,
            errorCode: _classifyTelemetryError(error),
            errorMessage: errorMessage.value,
          );
        }
      },
      cancelOnError: true,
    );
  }

  Future<void> retryLastAction() async {
    if (_failedDuringInstall && isFileCachedAndVerified.value) {
      await startInstall();
    } else {
      final cached = availableUpdate.value != null
          ? await repository.getCachedVerifiedFirmware(availableUpdate.value!)
          : null;
      if (cached != null) {
        isFileCachedAndVerified.value = true;
        await startInstall();
      } else {
        await startDownload();
      }
    }
  }

  @override
  void onClose() {
    _lifecycleListener?.dispose();
    _downloadSubscription?.cancel();
    _installSubscription?.cancel();
    super.onClose();
  }
}
