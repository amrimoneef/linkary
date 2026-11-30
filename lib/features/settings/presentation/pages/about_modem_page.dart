import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:iconsax/iconsax.dart';
import 'package:linkary/core/widgets/spinning_icon.dart';

import '../../../modem_firmware_update/presentation/controllers/modem_firmware_controller.dart';
import '../../domain/entities/modem_info_entity.dart';
import '../controllers/about_modem_controller.dart';

class _ModemInfoRowItem {
  final IconData icon;
  final Color accentColor;
  final String label;
  final String value;
  final bool isLtr;
  final bool copyable;

  const _ModemInfoRowItem({
    required this.icon,
    required this.accentColor,
    required this.label,
    required this.value,
    this.isLtr = false,
    this.copyable = false,
  });
}

class AboutModemPage extends StatefulWidget {
  final AboutModemController? controllerOverride;

  const AboutModemPage({super.key, this.controllerOverride});

  @override
  State<AboutModemPage> createState() => _AboutModemPageState();
}

class _AboutModemPageState extends State<AboutModemPage> {
  late final AboutModemController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controllerOverride ?? Get.find<AboutModemController>();
    if (widget.controllerOverride == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _controller.fetchModemInfo(silent: true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0A0E21) : const Color(0xFFF4F7FC);
    final cardColor = isDark ? const Color(0xFF16213E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF111827);
    final subTextColor = isDark ? Colors.white60 : const Color(0xFF6B7280);
    const primaryGlow = Color(0xFF4A90E2);
    const indigoGlow = Color(0xFF6366F1);

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          Positioned(
            top: -110,
            left: -90,
            child: IgnorePointer(
              child: Container(
                width: 320,
                height: 320,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      primaryGlow.withValues(alpha: isDark ? 0.28 : 0.16),
                      primaryGlow.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -120,
            right: -90,
            child: IgnorePointer(
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      indigoGlow.withValues(alpha: isDark ? 0.22 : 0.12),
                      indigoGlow.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(context, textColor, isDark),
                Expanded(
                  child: Obx(() {
                    final info = _controller.modemInfo.value;
                    final loading = _controller.isLoading.value;
                    final error = _controller.errorMessage.value;

                    if (loading && info == null) {
                      return _buildLoadingState(subTextColor);
                    }

                    if (error != null && info == null) {
                      return _buildErrorState(
                        error: error,
                        cardColor: cardColor,
                        textColor: textColor,
                        subTextColor: subTextColor,
                        isDark: isDark,
                      );
                    }

                    if (info == null) {
                      return _buildErrorState(
                        error: 'لا توجد بيانات متاحة حالياً.',
                        cardColor: cardColor,
                        textColor: textColor,
                        subTextColor: subTextColor,
                        isDark: isDark,
                      );
                    }

                    return RefreshIndicator(
                      onRefresh: () => _controller.fetchModemInfo(),
                      color: primaryGlow,
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildHeroModemCard(info, isDark),
                            const SizedBox(height: 18),
                            _buildImeiSpotlightCard(
                              info: info,
                              cardColor: cardColor,
                              textColor: textColor,
                              subTextColor: subTextColor,
                              isDark: isDark,
                            ),
                            const SizedBox(height: 20),
                            _buildSectionTitle(
                              title: 'هوية الجهاز',
                              icon: Iconsax.cpu_setting,
                              textColor: textColor,
                            ),
                            const SizedBox(height: 10),
                            _buildInfoGroupCard(
                              items: _buildDeviceIdentityItems(info),
                              cardColor: cardColor,
                              textColor: textColor,
                              subTextColor: subTextColor,
                              isDark: isDark,
                            ),
                            const SizedBox(height: 20),
                            _buildSectionTitle(
                              title: 'معلومات النظام',
                              icon: Iconsax.code_circle,
                              textColor: textColor,
                            ),
                            const SizedBox(height: 10),
                            _buildInfoGroupCard(
                              items: _buildSystemInfoItems(info),
                              cardColor: cardColor,
                              textColor: textColor,
                              subTextColor: subTextColor,
                              isDark: isDark,
                            ),
                            if (info.hasConnectionDetails) ...[
                              const SizedBox(height: 20),
                              _buildSectionTitle(
                                title: 'الاتصال والشبكة',
                                icon: Iconsax.global,
                                textColor: textColor,
                              ),
                              const SizedBox(height: 10),
                              _buildInfoGroupCard(
                                items: _buildConnectionItems(info),
                                cardColor: cardColor,
                                textColor: textColor,
                                subTextColor: subTextColor,
                                isDark: isDark,
                              ),
                            ],
                            const SizedBox(height: 22),
                            _buildCopyAllButton(
                              cardColor: cardColor,
                              textColor: textColor,
                              isDark: isDark,
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, Color textColor, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back_ios, color: textColor, size: 20),
            onPressed: () => Get.back(),
            tooltip: 'رجوع',
          ),
          Text(
            'حول المودم',
            style: TextStyle(
              color: textColor,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          Obx(() {
            final refreshing = _controller.isLoading.value;
            return IconButton(
              onPressed: refreshing ? null : () => _controller.fetchModemInfo(),
              tooltip: 'تحديث المعلومات',
              icon: refreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: (isDark ? Colors.white : const Color(0xFF4A90E2))
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Iconsax.refresh,
                        size: 18,
                        color: isDark ? Colors.white : const Color(0xFF4A90E2),
                      ),
                    ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildLoadingState(Color subTextColor) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Color(0xFF4A90E2)),
          const SizedBox(height: 14),
          Text(
            'جاري قراءة معلومات المودم...',
            style: TextStyle(
              color: subTextColor,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState({
    required String error,
    required Color cardColor,
    required Color textColor,
    required Color subTextColor,
    required bool isDark,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.redAccent.withValues(alpha: 0.25),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.redAccent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Iconsax.wifi_square,
                  color: Colors.redAccent,
                  size: 30,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'تعذر الوصول لبيانات المودم',
                style: TextStyle(
                  color: textColor,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: subTextColor,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                onPressed: () => _controller.fetchModemInfo(),
                icon: const Icon(Iconsax.refresh, size: 18),
                label: const Text(
                  'إعادة المحاولة',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4A90E2),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroModemCard(ModemInfoEntity info, bool isDark) {
    final gradientColors = isDark
        ? const [Color(0xFF16213E), Color(0xFF1E3C72)]
        : const [Color(0xFF4A90E2), Color(0xFF2563EB)];

    final title = info.modelCode.isNotEmpty
        ? info.modelCode.startsWith("M56")
        ? 'SAM M50 PRO' : info.modelCode.startsWith("M50")
        ? 'SAM M50' : 'مودم غير معروف'
        : 'مودم Sam4G';
    final subtitleParts = <String>[
      info.formattedDeviceType,
      if (info.platform.isNotEmpty) info.platform,
    ];

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradientColors,
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: gradientColors.last.withValues(alpha: isDark ? 0.38 : 0.28),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            left: -35,
            top: -35,
            child: CircleAvatar(
              radius: 75,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Positioned(
            right: -25,
            bottom: -40,
            child: CircleAvatar(
              radius: 65,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Image.asset(
                      'assets/images/الشعار ابيض.png',
                      height: 24,
                      fit: BoxFit.contain,
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (info.batteryCapacity >= 0) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  info.isCharging
                                      ? Iconsax.battery_charging
                                      : Iconsax.battery_full,
                                  color: Colors.white,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${info.batteryCapacity}%',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.16),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                      width: 1.5,
                    ),
                  ),
                  child: const Icon(
                    Iconsax.cpu,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitleParts.join(' • '),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 16),
                _buildFirmwareCheckAction(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFirmwareCheckAction() {
    final firmwareController = Get.isRegistered<ModemFirmwareController>()
        ? Get.find<ModemFirmwareController>()
        : null;
    if (firmwareController == null) {
      return _buildFirmwareCheckPill(isChecking: false, onTap: null);
    }

    return Obx(
      () => _buildFirmwareCheckPill(
        isChecking: firmwareController.isChecking.value,
        onTap: () => firmwareController.checkForUpdate(isManual: true),
      ),
    );
  }

  Widget _buildFirmwareCheckPill({
    required bool isChecking,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      key: const Key('check_modem_update_button'),
      onTap: isChecking ? null : onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpinningIcon(
              isSpinning: isChecking,
              child: const Icon(
                Iconsax.refresh_circle,
                color: Colors.white,
                size: 16,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              isChecking ? 'جاري الفحص....' : 'فحص تحديثات المودم',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImeiSpotlightCard({
    required ModemInfoEntity info,
    required Color cardColor,
    required Color textColor,
    required Color subTextColor,
    required bool isDark,
  }) {
    final imeiText = info.hasImei ? info.imei : 'غير متوفر';

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFF4A90E2).withValues(alpha: isDark ? 0.45 : 0.3),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4A90E2).withValues(alpha: isDark ? 0.2 : 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF4A90E2), Color(0xFF6366F1)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Iconsax.finger_scan,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'رقم IMEI',
                      style: TextStyle(
                        color: textColor,
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'المعرّف الدولي الفريد لجهاز المودم',
                      style: TextStyle(
                        color: subTextColor,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          InkWell(
            onTap: info.hasImei
                ? () => _controller.copyValue(
                      label: 'رقم IMEI',
                      value: info.imei,
                      isImei: true,
                    )
                : null,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF0A0E21).withValues(alpha: 0.65)
                    : const Color(0xFFF4F7FC),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: (isDark ? Colors.white : const Color(0xFF4A90E2))
                      .withValues(alpha: 0.14),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(
                        imeiText,
                        textAlign: TextAlign.start,
                        style: TextStyle(
                          color: info.hasImei ? textColor : subTextColor,
                          fontSize: info.hasImei ? 18 : 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: info.hasImei ? 1.4 : 0.0,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  if (info.hasImei) ...[
                    const SizedBox(width: 10),
                    Obx(() {
                      final copied = _controller.isImeiCopied.value;
                      return Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const Key('copy_imei_button'),
                          onTap: () => _controller.copyValue(
                            label: 'رقم IMEI',
                            value: info.imei,
                            isImei: true,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: copied
                                    ? const [Color(0xFF10B981), Color(0xFF059669)]
                                    : const [Color(0xFF4A90E2), Color(0xFF2563EB)],
                              ),
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(
                                  color: (copied
                                          ? const Color(0xFF10B981)
                                          : const Color(0xFF2563EB))
                                      .withValues(alpha: 0.3),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  copied ? Iconsax.tick_circle : Iconsax.copy,
                                  color: Colors.white,
                                  size: 16,
                                ),
                                Text(
                                  copied ? 'تم النسخ' : '',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle({
    required String title,
    required IconData icon,
    required Color textColor,
  }) {
    return Row(
      children: [
        Icon(icon, size: 18, color: const Color(0xFF4A90E2)),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            color: textColor,
            fontSize: 15.5,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildInfoGroupCard({
    required List<_ModemInfoRowItem> items,
    required Color cardColor,
    required Color textColor,
    required Color subTextColor,
    required bool isDark,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.06),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.05),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            _buildInfoRow(
              item: items[i],
              textColor: textColor,
              subTextColor: subTextColor,
              isDark: isDark,
            ),
            if (i < items.length - 1)
              Divider(
                height: 1,
                indent: 58,
                endIndent: 16,
                color: (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: 0.08),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildInfoRow({
    required _ModemInfoRowItem item,
    required Color textColor,
    required Color subTextColor,
    required bool isDark,
  }) {
    final displayValue = item.value.isNotEmpty ? item.value : 'غير متوفر';
    final canCopy = item.copyable && item.value.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: item.accentColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(item.icon, color: item.accentColor, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label,
                  style: TextStyle(
                    color: subTextColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Directionality(
                  textDirection: item.isLtr ? TextDirection.ltr : TextDirection.rtl,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SelectableText(
                      displayValue,
                      style: TextStyle(
                        color: item.value.isNotEmpty ? textColor : subTextColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (canCopy)
            IconButton(
              onPressed: () => _controller.copyValue(
                label: item.label,
                value: item.value,
              ),
              tooltip: 'نسخ ${item.label}',
              icon: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: (isDark ? Colors.white : const Color(0xFF4A90E2))
                      .withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Iconsax.copy,
                  size: 16,
                  color: isDark ? Colors.white70 : const Color(0xFF4A90E2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCopyAllButton({
    required Color cardColor,
    required Color textColor,
    required bool isDark,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('copy_all_modem_info_button'),
        onTap: _controller.copyAllInfo,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 18),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: const Color(0xFF4A90E2)
                  .withValues(alpha: isDark ? 0.45 : 0.35),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Iconsax.document_copy,
                color: Color(0xFF4A90E2),
                size: 19,
              ),
              const SizedBox(width: 8),
              Text(
                'نسخ جميع معلومات المودم',
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_ModemInfoRowItem> _buildDeviceIdentityItems(ModemInfoEntity info) {
    return [
      _ModemInfoRowItem(
        icon: Iconsax.box,
        accentColor: const Color(0xFF6366F1),
        label: 'الموديل',
        value: info.modelCode,
        isLtr: true,
      ),
      _ModemInfoRowItem(
        icon: Iconsax.barcode,
        accentColor: const Color(0xFF0EA5E9),
        label: 'الرقم التسلسلي (S/N)',
        value: info.serialNumber,
        isLtr: true,
        copyable: true,
      ),
      _ModemInfoRowItem(
        icon: Iconsax.simcard,
        accentColor: const Color(0xFF10B981),
        label: 'رقم الشريحة (IMSI)',
        value: info.imsi,
        isLtr: true,
        copyable: true,
      ),
      _ModemInfoRowItem(
        icon: Iconsax.mobile,
        accentColor: const Color(0xFFF59E0B),
        label: 'نوع الجهاز',
        value: info.formattedDeviceType,
        isLtr: true,
      ),
      if (info.platform.isNotEmpty)
        _ModemInfoRowItem(
          icon: Iconsax.cpu,
          accentColor: const Color(0xFF8B5CF6),
          label: 'المعالج / المنصة',
          value: info.platform,
          isLtr: true,
        ),
    ];
  }

  List<_ModemInfoRowItem> _buildSystemInfoItems(ModemInfoEntity info) {
    return [
      _ModemInfoRowItem(
        icon: Iconsax.shield_tick,
        accentColor: const Color(0xFF3B82F6),
        label: 'إصدار السوفتوير',
        value: info.swVersion,
        isLtr: true,
        copyable: true,
      ),
      if (info.hwVersion.isNotEmpty)
        _ModemInfoRowItem(
          icon: Iconsax.setting_2,
          accentColor: const Color(0xFF14B8A6),
          label: 'إصدار الهاردوير',
          value: info.hwVersion,
          isLtr: true,
        ),
      _ModemInfoRowItem(
        icon: Iconsax.link_2,
        accentColor: const Color(0xFF6366F1),
        label: 'عنوان الإدارة',
        value: info.domain,
        isLtr: true,
        copyable: true,
      ),
    ];
  }

  List<_ModemInfoRowItem> _buildConnectionItems(ModemInfoEntity info) {
    final networkLabel = [
      if (info.networkName.isNotEmpty && info.networkName != 'Unknown')
        info.networkName,
      if (info.networkType.isNotEmpty && info.networkType != 'Unknown')
        info.networkType,
    ].join(' • ');

    return [
      if (networkLabel.isNotEmpty)
        _ModemInfoRowItem(
          icon: Iconsax.wifi,
          accentColor: const Color(0xFF10B981),
          label: 'الشبكة',
          value: networkLabel,
        ),
      if (info.ipv4Ip.isNotEmpty && info.ipv4Ip != '0.0.0.0')
        _ModemInfoRowItem(
          icon: Iconsax.global,
          accentColor: const Color(0xFF0EA5E9),
          label: 'عنوان IP',
          value: info.ipv4Ip,
          isLtr: true,
          copyable: true,
        ),
      if (info.phoneNumber.isNotEmpty && info.phoneNumber != 'غير متوفر')
        _ModemInfoRowItem(
          icon: Iconsax.call,
          accentColor: const Color(0xFFF59E0B),
          label: 'رقم الخط',
          value: info.phoneNumber,
          isLtr: true,
          copyable: true,
        ),
    ];
  }
}
