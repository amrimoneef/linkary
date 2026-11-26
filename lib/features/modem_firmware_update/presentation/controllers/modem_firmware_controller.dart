import 'dart:async';
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../core/widgets/custom_snackbar.dart';
import '../../../settings/presentation/pages/reboot_countdown_page.dart';
import '../../domain/entities/modem_firmware_update_entity.dart';
import '../../domain/repositories/modem_firmware_repository.dart';
import '../../domain/usecases/check_modem_firmware_update_usecase.dart';
import '../../domain/usecases/install_modem_firmware_usecase.dart';
import '../widgets/modem_firmware_update_dialog.dart';

class ModemFirmwareController extends GetxController {
  final CheckModemFirmwareUpdateUseCase checkUpdateUseCase;
  final InstallModemFirmwareUseCase installFirmwareUseCase;
  final ModemFirmwareRepository repository;
  final DeviceInfoPlugin deviceInfoPlugin;

  ModemFirmwareController({
    required this.checkUpdateUseCase,
    required this.installFirmwareUseCase,
    required this.repository,
    DeviceInfoPlugin? deviceInfoPlugin,
  }) : deviceInfoPlugin = deviceInfoPlugin ?? DeviceInfoPlugin();

  final RxBool isChecking = false.obs;
  final Rx<FirmwareInstallStage> installStage = FirmwareInstallStage.idle.obs;
  final RxDouble progress = 0.0.obs;
  final RxString statusMessage = ''.obs;
  final RxnString errorMessage = RxnString();

  final Rxn<ModemFirmwareUpdateEntity> availableUpdate = Rxn<ModemFirmwareUpdateEntity>();
  final Rxn<ModemDeviceIdentity> modemIdentity = Rxn<ModemDeviceIdentity>();

  StreamSubscription<FirmwareUpdateProgress>? _installSubscription;
  bool _hasCheckedOnStartup = false;

  bool get isUpdating =>
      installStage.value == FirmwareInstallStage.downloading ||
      installStage.value == FirmwareInstallStage.verifying ||
      installStage.value == FirmwareInstallStage.uploadingToModem ||
      installStage.value == FirmwareInstallStage.flashing ||
      installStage.value == FirmwareInstallStage.rebooting;

  Future<void> checkOnStartup() async {
    if (_hasCheckedOnStartup) return;
    _hasCheckedOnStartup = true;
    await checkForUpdate(isManual: false);
  }

  Future<void> checkForUpdate({bool isManual = false}) async {
    if (isChecking.value || isUpdating) return;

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

      final result = await checkUpdateUseCase.execute(
        androidVersion: androidVersion,
        androidSdk: androidSdk,
        appVersion: appVersion,
        ignoreSnooze: isManual,
      );

      modemIdentity.value = result.identity;

      if (result.update == null) {
        availableUpdate.value = null;
        if (isManual) {
          CustomSnackbar.showSuccess(
            'المودم محدث',
            'يعمل المودم حالياً على أحدث إصدار متوافق (${result.identity.swVersion}).',
          );
        }
        return;
      }

      availableUpdate.value = result.update;

      if (!isManual && result.isSnoozed && !result.update!.isMandatory) {
        return;
      }

      installStage.value = FirmwareInstallStage.idle;
      progress.value = 0.0;
      statusMessage.value = '';
      errorMessage.value = null;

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

  Future<void> remindLater() async {
    final update = availableUpdate.value;
    if (update != null && !update.isMandatory) {
      await repository.snoozeRelease(update.snoozeKey, update.remindAfterHours);
    }
    if (Get.isDialogOpen == true) {
      Get.back();
    }
  }

  Future<void> startUpdate() async {
    final update = availableUpdate.value;
    final identity = modemIdentity.value;
    if (update == null || identity == null || isUpdating) return;

    await _installSubscription?.cancel();
    errorMessage.value = null;
    progress.value = 0.0;
    installStage.value = FirmwareInstallStage.downloading;
    statusMessage.value = 'جاري التحضير لتنزيل التحديث...';

    _installSubscription = installFirmwareUseCase
        .execute(update: update, identity: identity)
        .listen(
      (event) {
        installStage.value = event.stage;
        progress.value = event.progress;
        statusMessage.value = event.message;

        if (event.stage == FirmwareInstallStage.completed) {
          if (Get.isDialogOpen == true) {
            Get.back();
          }
          Get.offAll(() => const RebootCountdownPage());
        }
      },
      onError: (Object error) {
        installStage.value = FirmwareInstallStage.failed;
        errorMessage.value = error.toString().replaceFirst('Exception: ', '');
        statusMessage.value = errorMessage.value ?? 'حدث خطأ غير متوقع أثناء التحديث.';
      },
      cancelOnError: true,
    );
  }

  @override
  void onClose() {
    _installSubscription?.cancel();
    super.onClose();
  }
}
