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
    if (Get.context == null) return;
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

      final isUpdating = controller.isUpdating;
      final isFailed = controller.installStage.value == FirmwareInstallStage.failed;
      final lowBattery = identity.requiresBatteryCheck && !identity.hasSufficientBattery;

      return PopScope(
        canPop: !isUpdating && !update.isMandatory,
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
                  _buildHeaderIcon(isUpdating: isUpdating, isFailed: isFailed),
                  const SizedBox(height: 16),

                  // شارة الاستهداف (أندرويد + المودم)
                  // _buildTargetBadge(update),
                  // if (update.isFromTestServer) ...[
                  //   const SizedBox(height: 6),
                  //   Text(
                  //     'خادم الاختبار: ${update.sourceHost}',
                  //     style: TextStyle(
                  //       color: subTextColor,
                  //       fontSize: 11,
                  //       fontWeight: FontWeight.w500,
                  //     ),
                  //   ),
                  // ],
                  // const SizedBox(height: 12),

                  // العنوان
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

                  if (!isUpdating && !isFailed) ...[
                    // نص الرسالة القادمة من الخادم
                    Container(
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
                        update.message.isNotEmpty
                            ? update.message
                            : 'يتوفر تحديث جديد لنظام المودم لتحسين الاستقرار والتوافق مع نظام جهازك.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: subTextColor,
                          fontSize: 13.5,
                          height: 1.6,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // شريط مقارنة الإصدار والحجم
                    _buildVersionInfoRow(
                      update: update,
                      identity: identity,
                      boxBg: boxBg,
                      textColor: textColor,
                      subTextColor: subTextColor,
                    ),

                    if (lowBattery) ...[
                      const SizedBox(height: 12),
                      _buildBatteryWarning(identity.batteryCapacity),
                    ],

                    const SizedBox(height: 22),
                    _buildPromptActions(
                      update: update,
                      lowBattery: lowBattery,
                      subTextColor: subTextColor,
                    ),
                  ] else if (isUpdating) ...[
                    const SizedBox(height: 6),
                    _buildProgressSection(
                      textColor: textColor,
                      subTextColor: subTextColor,
                      boxBg: boxBg,
                    ),
                  ] else if (isFailed) ...[
                    const SizedBox(height: 6),
                    _buildErrorSection(
                      subTextColor: subTextColor,
                      lowBattery: lowBattery,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildHeaderIcon({required bool isUpdating, required bool isFailed}) {
    final colors = isFailed
        ? const [Color(0xFFFF6B6B), Color(0xFFDC2626)]
        : const [Color(0xFF00C6FF), Color(0xFF0072FF)];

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
      child: Icon(
        isFailed
            ? Iconsax.warning_2
            : (isUpdating ? Iconsax.refresh_circle : Iconsax.cpu_setting),
        color: Colors.white,
        size: 36,
      ),
    );
  }

  Widget _buildTargetBadge(ModemFirmwareUpdateEntity update) {
    final hasAndroidTarget =
        update.targetAndroidVersion != null &&
        update.targetAndroidVersion!.trim().isNotEmpty &&
        update.targetAndroidVersion!.trim() != '*';

    final badgeText = hasAndroidTarget
        ? 'تحديث توافق أندرويد ${update.targetAndroidVersion}'
        : 'تحديث نظام المودم';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0072FF).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Iconsax.magic_star, color: Color(0xFF0072FF), size: 14),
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

  Widget _buildBatteryWarning(int capacity) {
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
              'بطارية المودم $capacity%. يرجى شحن المودم أو توصيله بالشاحن (45% فأعلى) قبل بدء التحديث.',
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

  Widget _buildPromptActions({
    required ModemFirmwareUpdateEntity update,
    required bool lowBattery,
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
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: lowBattery
                    ? [Colors.grey, Colors.grey.shade600]
                    : const [Color(0xFF00C6FF), Color(0xFF0072FF)],
              ),
              borderRadius: BorderRadius.circular(14),
              boxShadow: lowBattery
                  ? []
                  : [
                      BoxShadow(
                        color: const Color(0xFF0072FF).withValues(alpha: 0.35),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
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
              onPressed: lowBattery ? null : controller.startUpdate,
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Iconsax.direct_up, color: Colors.white, size: 18),
                  SizedBox(width: 6),
                  Text(
                    'تحديث الآن',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProgressSection({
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
          'يرجى عدم إيقاف تشغيل المودم أو فصل الواي فاي حتى يكتمل التحديث ويعيد المودم التشغيل.',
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

  Widget _buildErrorSection({
    required Color subTextColor,
    required bool lowBattery,
  }) {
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
            controller.errorMessage.value ?? 'تعذر إتمام التحديث.',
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
                onPressed: lowBattery ? null : controller.startUpdate,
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
