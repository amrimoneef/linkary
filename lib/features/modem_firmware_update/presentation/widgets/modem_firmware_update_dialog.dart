import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax/iconsax.dart';

import '../../domain/entities/modem_firmware_update_entity.dart';
import '../controllers/modem_firmware_controller.dart';

class ModemFirmwareUpdateDialog extends StatelessWidget {
  final ModemFirmwareController controller;

  const ModemFirmwareUpdateDialog({
    super.key,
    required this.controller,
  });

  static Future<void> show(ModemFirmwareController controller) async {
    if (Get.context == null || Get.isDialogOpen == true) return;
    await Get.dialog(
      ModemFirmwareUpdateDialog(controller: controller),
      barrierDismissible: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF16213E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subTextColor = isDark ? Colors.white70 : const Color(0xFF64748B);
    final boxBg = isDark
        ? Colors.black.withValues(alpha: 0.28)
        : const Color(0xFFF1F5F9);

    return Obx(() {
      final update = controller.availableUpdate.value;
      final identity = controller.modemIdentity.value;
      if (update == null || identity == null) {
        return const SizedBox.shrink();
      }

      final stage = controller.installStage.value;
      final isDownloading = controller.isDownloading;
      final isInstalling = controller.isInstalling;
      final isReadyToInstall = stage == FirmwareInstallStage.readyToInstall;
      final isFailed = stage == FirmwareInstallStage.failed;

      final strictBatteryOk = !identity.requiresBatteryCheck ||
          (identity.batteryCapacity >= 45);
      final batteryUnknown =
          identity.requiresBatteryCheck && identity.batteryCapacity < 0;

      return PopScope(
        canPop: !isInstalling && !update.isMandatory,
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: const Color(0xFF0072FF).withValues(alpha: 0.28),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0072FF).withValues(alpha: isDark ? 0.25 : 0.16),
                  blurRadius: 26,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeaderIcon(
                    isDownloading: isDownloading,
                    isInstalling: isInstalling,
                    isReadyToInstall: isReadyToInstall,
                    isFailed: isFailed,
                  ),
                  const SizedBox(height: 16),

                  _buildTargetBadge(update, isReadyToInstall: isReadyToInstall),
                  const SizedBox(height: 12),

                  Text(
                    update.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),

                  if (stage == FirmwareInstallStage.idle) ...[
                    _buildMessageBox(update.message, boxBg, subTextColor),
                    const SizedBox(height: 14),
                    _buildVersionInfoRow(
                      update: update,
                      identity: identity,
                      boxBg: boxBg,
                      textColor: textColor,
                      subTextColor: subTextColor,
                    ),
                    const SizedBox(height: 22),
                    _buildDownloadPromptActions(
                      update: update,
                      subTextColor: subTextColor,
                    ),
                  ] else if (isDownloading) ...[
                    _buildDownloadProgressSection(
                      textColor: textColor,
                      subTextColor: subTextColor,
                      boxBg: boxBg,
                    ),
                  ] else if (isReadyToInstall) ...[
                    _buildMessageBox(update.message, boxBg, subTextColor),
                    const SizedBox(height: 12),
                    _buildPreFlightChecklist(
                      identity: identity,
                      strictBatteryOk: strictBatteryOk,
                      batteryUnknown: batteryUnknown,
                      boxBg: boxBg,
                      textColor: textColor,
                      subTextColor: subTextColor,
                    ),
                    if (!strictBatteryOk) ...[
                      const SizedBox(height: 12),
                      _buildBatteryWarning(identity.batteryCapacity),
                    ],
                    if (controller.isHotspotActiveOnPhone.value ||
                        (controller.wifiTxLinkSpeedMbps.value > 0 &&
                            controller.wifiTxLinkSpeedMbps.value <= 15)) ...[
                      const SizedBox(height: 10),
                      _buildWifiLinkWarning(
                        isHotspotActive: controller.isHotspotActiveOnPhone.value,
                        txMbps: controller.wifiTxLinkSpeedMbps.value,
                      ),
                    ],
                    const SizedBox(height: 20),
                    _buildInstallPromptActions(
                      update: update,
                      canInstall: strictBatteryOk,
                      subTextColor: subTextColor,
                    ),
                  ] else if (isInstalling) ...[
                    const SizedBox(height: 6),
                    _buildInstallProgressSection(
                      textColor: textColor,
                      subTextColor: subTextColor,
                      boxBg: boxBg,
                    ),
                  ] else if (isFailed) ...[
                    const SizedBox(height: 6),
                    _buildErrorSection(subTextColor: subTextColor),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildHeaderIcon({
    required bool isDownloading,
    required bool isInstalling,
    required bool isReadyToInstall,
    required bool isFailed,
  }) {
    final List<Color> colors;
    final IconData icon;

    if (isFailed) {
      colors = const [Color(0xFFFF6B6B), Color(0xFFDC2626)];
      icon = Iconsax.warning_2;
    } else if (isReadyToInstall) {
      colors = const [Color(0xFF34D399), Color(0xFF059669)];
      icon = Iconsax.tick_circle;
    } else if (isDownloading) {
      colors = const [Color(0xFF38BDF8), Color(0xFF0284C7)];
      icon = Iconsax.arrow_down_2;
    } else if (isInstalling) {
      colors = const [Color(0xFF00C6FF), Color(0xFF0072FF)];
      icon = Iconsax.refresh_circle;
    } else {
      colors = const [Color(0xFF00C6FF), Color(0xFF0072FF)];
      icon = Iconsax.cpu_setting;
    }

    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.last.withValues(alpha: 0.38),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: 36),
    );
  }

  Widget _buildTargetBadge(
    ModemFirmwareUpdateEntity update, {
    required bool isReadyToInstall,
  }) {
    if (isReadyToInstall) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF10B981).withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Iconsax.shield_tick, color: Color(0xFF10B981), size: 14),
            SizedBox(width: 6),
            Text(
              'ملف التحديث جاهز يمكنك تثبيته',
              style: TextStyle(
                color: Color(0xFF10B981),
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    const badgeText = 'تحديث نظام المودم';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0072FF).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 6),
          Text(
            badgeText,
            style: const TextStyle(
              color: Color(0xFF0072FF),
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBox(String message, Color boxBg, Color subTextColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: boxBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.grey.withValues(alpha: 0.14),
        ),
      ),
      child: Text(
        message.isNotEmpty
            ? message
            : 'يتوفر تحديث جديد لنظام المودم لتحسين الاستقرار والتوافق مع نظام جهازك.',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: subTextColor,
          fontSize: 13.5,
          height: 1.6,
        ),
      ),
    );
  }

  Widget _buildVersionInfoRow({
    required ModemFirmwareUpdateEntity update,
    required ModemDeviceIdentity identity,
    required Color boxBg,
    required Color textColor,
    required Color subTextColor,
  }) {
    final sizeMb = update.fileSize > 0
        ? '${(update.fileSize / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '--';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: boxBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الإصدار الحالي', style: TextStyle(color: subTextColor, fontSize: 11)),
                const SizedBox(height: 2),
                Text(
                  identity.swVersion,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textColor, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Icon(Iconsax.arrow_left_3, size: 16, color: Color(0xFF0072FF)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('الإصدار الجديد ($sizeMb)', style: TextStyle(color: subTextColor, fontSize: 11)),
                const SizedBox(height: 2),
                Text(
                  update.targetModemVersion,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF10B981),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreFlightChecklist({
    required ModemDeviceIdentity identity,
    required bool strictBatteryOk,
    required bool batteryUnknown,
    required Color boxBg,
    required Color textColor,
    required Color subTextColor,
  }) {
    final batteryLabel = batteryUnknown
        ? 'غير مقروءة (اضغط تحديث)'
        : '${identity.batteryCapacity}% ${identity.isCharging ? "(يشحن)" : ""}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: boxBg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          _checkRow(
            icon: Icons.check_circle_rounded,
            color: const Color(0xFF10B981),
            label: 'التحقق من ملف التحديث (سليم)',
            textColor: textColor,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                strictBatteryOk ? Icons.check_circle_rounded : Icons.error_rounded,
                color: strictBatteryOk ? const Color(0xFF10B981) : Colors.amber,
                size: 16,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'بطارية المودم: $batteryLabel (الحد المطلوب ≥ 45%)',
                  style: TextStyle(
                    color: strictBatteryOk ? textColor : Colors.amber,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              InkWell(
                onTap: controller.isRefreshingBattery.value
                    ? null
                    : controller.refreshBatteryStatus,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: controller.isRefreshingBattery.value
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(Iconsax.refresh, size: 15, color: subTextColor),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _checkRow({
    required IconData icon,
    required Color color,
    required String label,
    required Color textColor,
  }) {
    return Row(
      children: [
        Icon(icon, color: color, size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBatteryWarning(int capacity) {
    final msg = capacity < 0
        ? 'تعذر التأكد من نسبة بطارية المودم. اضغط على زر التحديث بجانب البطارية للتأكد أنها 45% فأعلى.'
        : 'بطارية المودم حالياً $capacity%. لا يمكن بدء التثبيت إلا إذا كانت 45% فأعلى حتى لو كان متصلاً بالشاحن.';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Iconsax.battery_charging, color: Colors.amber, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(
                color: Colors.amber,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWifiLinkWarning({
    required bool isHotspotActive,
    required int txMbps,
  }) {
    final msg = isHotspotActive
        ? 'تنبيه: نقطة الاتصال المحمولة (Hotspot) في هاتفك مفعّلة حالياً، مما يبطئ رفع التحديث للمودم وقد يقطع الاتصال. يُنصح بإيقافها قبل الضغط على «تثبيت الآن».'
        : 'تنبيه: سرعة ارتباط الواي فاي بالمودم منخفضة حالياً ($txMbps Mbps). يُنصح بالاقتراب من المودم قبل بدء التثبيت لتفادي بطء أو تقطع الرفع.';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.deepOrange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.deepOrangeAccent.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Iconsax.wifi_square, color: Colors.deepOrangeAccent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(
                color: Colors.deepOrangeAccent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadPromptActions({
    required ModemFirmwareUpdateEntity update,
    required Color subTextColor,
  }) {
    return Row(
      children: [
        if (!update.isMandatory) ...[
          Expanded(
            flex: 2,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: controller.remindLater,
              child: Text(
                'التذكير لاحقاً',
                style: TextStyle(
                  color: subTextColor,
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          flex: 3,
          child: _gradientActionButton(
            label: 'تنزيل التحديث',
            icon: Iconsax.arrow_down_2,
            enabled: true,
            colors: const [Color(0xFF00C6FF), Color(0xFF0072FF)],
            onPressed: controller.startDownload,
          ),
        ),
      ],
    );
  }

  Widget _buildInstallPromptActions({
    required ModemFirmwareUpdateEntity update,
    required bool canInstall,
    required Color subTextColor,
  }) {
    return Row(
      children: [
        if (!update.isMandatory) ...[
          Expanded(
            flex: 2,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () {
                if (Get.isDialogOpen == true) Get.back();
              },
              child: Text(
                'تثبيت لاحقاً',
                style: TextStyle(
                  color: subTextColor,
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          flex: 3,
          child: _gradientActionButton(
            label: 'تثبيت الآن',
            icon: Iconsax.direct_up,
            enabled: canInstall,
            colors: canInstall
                ? const [Color(0xFF10B981), Color(0xFF059669)]
                : [Colors.grey, Colors.grey.shade600],
            onPressed: canInstall ? controller.startInstall : null,
          ),
        ),
      ],
    );
  }

  Widget _gradientActionButton({
    required String label,
    required IconData icon,
    required bool enabled,
    required List<Color> colors,
    required VoidCallback? onPressed,
  }) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: colors),
        borderRadius: BorderRadius.circular(14),
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: colors.last.withValues(alpha: 0.35),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : [],
      ),
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDownloadProgressSection({
    required Color textColor,
    required Color subTextColor,
    required Color boxBg,
  }) {
    final pct = (controller.progress.value * 100).round();
    final recBytes = controller.receivedBytes.value;
    final totBytes = controller.totalBytes.value;
    final speedBps = controller.speedBytesPerSec.value;

    final recMb = (recBytes / (1024 * 1024)).toStringAsFixed(1);
    final totMb = totBytes > 0 ? (totBytes / (1024 * 1024)).toStringAsFixed(1) : '--';
    final speedText = speedBps > 0 ? '${(speedBps / 1024).round()} KB/s' : '-- KB/s';

    String etaText = '';
    if (speedBps > 0 && totBytes > recBytes) {
      final secs = ((totBytes - recBytes) / speedBps).round();
      if (secs < 60) {
        etaText = ' • متبقي ~$secs ث';
      } else {
        etaText = ' • متبقي ~${(secs / 60).ceil()} د';
      }
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: boxBg,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '$recMb / $totMb MB',
                      style: TextStyle(
                        color: textColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '$pct%',
                    style: const TextStyle(
                      color: Color(0xFF0072FF),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: totBytes > 0 ? controller.progress.value : null,
                  minHeight: 8,
                  backgroundColor: Colors.grey.withValues(alpha: 0.2),
                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF0072FF)),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'السرعة: $speedText$etaText',
                style: TextStyle(color: subTextColor, fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'يمكنك اكمال عملك و الخروج من التطبيق أو إطفاء الشاشة، سيستمر التنزيل في الخلفية مع استكمال تلقائي عند انقطاع الشبكة.',
          textAlign: TextAlign.center,
          style: TextStyle(color: subTextColor, fontSize: 11.5, height: 1.5),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: controller.cancelDownload,
                child: const Text(
                  'إلغاء',
                  style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                onPressed: controller.hideToBackground,
                icon: const Icon(Iconsax.export_3, size: 17),
                label: const Text(
                  'إخفاء (في الخلفية)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0072FF),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildInstallProgressSection({
    required Color textColor,
    required Color subTextColor,
    required Color boxBg,
  }) {
    final stage = controller.installStage.value;
    final pct = (controller.progress.value * 100).round();
    final isIndeterminate = stage == FirmwareInstallStage.verifying ||
        stage == FirmwareInstallStage.flashing ||
        stage == FirmwareInstallStage.rebooting;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: boxBg,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      controller.statusMessage.value,
                      style: TextStyle(
                        color: textColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!isIndeterminate)
                    Text(
                      '$pct%',
                      style: const TextStyle(
                        color: Color(0xFF0072FF),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: isIndeterminate ? null : controller.progress.value,
                  minHeight: 8,
                  backgroundColor: Colors.grey.withValues(alpha: 0.2),
                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF0072FF)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'يرجى إبقاء التطبيق مفتوحاً وعدم إطفاء المودم أو فصل شبكة الواي فاي حتى يكتمل التثبيت ويعيد المودم التشغيل.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: subTextColor,
            fontSize: 12,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorSection({required Color subTextColor}) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
          ),
          child: Text(
            controller.errorMessage.value ?? 'تعذر إتمام العملية.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.redAccent,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: () {
                  if (Get.isDialogOpen == true) Get.back();
                },
                child: Text(
                  'إغلاق',
                  style: TextStyle(color: subTextColor, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: ElevatedButton(
                onPressed: controller.retryLastAction,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0072FF),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('إعادة المحاولة', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
