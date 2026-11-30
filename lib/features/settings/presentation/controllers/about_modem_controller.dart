import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../../core/widgets/custom_snackbar.dart';
import '../../domain/entities/modem_info_entity.dart';
import '../../domain/usecases/get_modem_info_usecase.dart';

/// متحكم شاشة "حول المودم" لإدارة جلب بيانات المودم ونسخ رقم IMEI وبقية التفاصيل.
class AboutModemController extends GetxController {
  final GetModemInfoUseCase getModemInfoUseCase;

  AboutModemController({required this.getModemInfoUseCase});

  final Rxn<ModemInfoEntity> modemInfo = Rxn<ModemInfoEntity>();
  final RxBool isLoading = false.obs;
  final RxnString errorMessage = RxnString();
  final RxBool isImeiCopied = false.obs;
  final RxnString lastCopiedField = RxnString();

  Timer? _copiedResetTimer;

  @override
  void onInit() {
    super.onInit();
    fetchModemInfo();
  }

  Future<void> fetchModemInfo({bool silent = false}) async {
    if (!silent || modemInfo.value == null) {
      isLoading.value = true;
    }
    errorMessage.value = null;

    try {
      final info = await getModemInfoUseCase.execute();
      modemInfo.value = info;
    } catch (e) {
      final cleaned = e.toString().replaceFirst('Exception: ', '').trim();
      errorMessage.value = cleaned.isNotEmpty
          ? cleaned
          : 'تعذر جلب معلومات المودم. يرجى التأكد من الاتصال بالمودم.';
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> copyValue({
    required String label,
    required String value,
    bool isImei = false,
  }) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: trimmed));
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {}

    isImeiCopied.value = isImei;
    lastCopiedField.value = label;

    _copiedResetTimer?.cancel();
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      isImeiCopied.value = false;
      lastCopiedField.value = null;
    });

    try {
      if (Get.context != null) {
        CustomSnackbar.showSuccess(
          'تم النسخ',
          'تم نسخ $label إلى الحافظة',
        );
      }
    } catch (_) {}
  }

  Future<void> copyAllInfo() async {
    final info = modemInfo.value;
    if (info == null) return;

    await Clipboard.setData(ClipboardData(text: info.buildShareableSummary()));
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {}

    lastCopiedField.value = 'جميع المعلومات';
    _copiedResetTimer?.cancel();
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      isImeiCopied.value = false;
      lastCopiedField.value = null;
    });

    try {
      if (Get.context != null) {
        CustomSnackbar.showSuccess(
          'تم النسخ',
          'تم نسخ جميع معلومات المودم بنجاح',
        );
      }
    } catch (_) {}
  }

  @override
  void onClose() {
    _copiedResetTimer?.cancel();
    super.onClose();
  }
}
