import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:workmanager/workmanager.dart';
import 'core/theme/app_theme.dart';
import 'core/di/injection_container.dart' as di;
import 'core/services/app_security_service.dart';
import 'core/services/battery_monitor_service.dart';
import 'core/services/fcm_notification_service.dart';
import 'features/connected_devices/infrastructure/services/background_device_monitor.dart';
import 'features/connected_devices/infrastructure/services/device_notification_service.dart';
import 'features/connected_devices/presentation/pages/connected_devices_page.dart';
import 'features/modem_firmware_update/infrastructure/services/firmware_background_download_bridge.dart';
import 'features/quick_tools_and_widgets/infrastructure/services/widget_refresh_task.dart';
import 'features/quick_search/presentation/widgets/global_search_gesture_wrapper.dart';
import 'features/splash/presentation/pages/splash_page.dart';

/// نقطة الدخول الموحدة لجميع مهام الخلفية (Workmanager)
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == batteryMonitorTask) {
      await BatteryMonitorService.checkBatteryAndNotify();
    } else if (task == quotaExpiryMonitorTask) {
      await BatteryMonitorService.checkQuotaAndNotify();
      await BatteryMonitorService.checkExpiryAndNotify();
    } else if (task == backgroundDeviceMonitorTask) {
      await DeviceNotificationService.initialize();
      await BackgroundDeviceMonitor.checkDevicesAndNotify();
    } else if (task == widgetRefreshTask) {
      // تحديث يدوي من زر التحديث — بلا rate-limit
      await WidgetRefreshTask.run(isManual: true);
    } else if (task == widgetScreenUnlockTask) {
      // تحديث تلقائي عند فتح الشاشة — مع rate-limit 3 دقائق
      await WidgetRefreshTask.run(isManual: false);
    } else if (task == firmwareDownloadWorkTask) {
      return await FirmwareBackgroundDownloadBridge.runWorkmanagerDownloadTask(inputData);
    }
    return Future.value(true);
  });
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await di.initDI();

  // 🛡️ تهيئة نظام الحماية ضد الهندسة العكسية والعبث
  await AppSecurityService.instance.initialize();
  
  // تهيئة خدمة مراقبة البطارية في الخلفية
  await BatteryMonitorService.initialize();

  // 🔔 تهيئة خدمة الإشعارات التفاعلية للأجهزة المتصلة (حظر، توثيق، تجاهل)
  await DeviceNotificationService.initialize(
    onOpenConnectedDevices: () {
      Get.to(() => const ConnectedDevicesPage());
    },
  );

  // تهيئة خدمة الإشعارات (Firebase Cloud Messaging) دون تعطيل بدء التطبيق
  FcmNotificationService().initialize();

  runApp(const ModemApp());
}

class ModemApp extends StatelessWidget {
  const ModemApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: 'إعدادات مودم SAM4G', // لمسة شخصية لعلامتك التجارية
      themeMode: ThemeMode.dark, // جعل الثيم الليلي هو الافتراضي
      debugShowCheckedModeBanner: false, 
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      
      // إعدادات التوطين واللغة العربية
      locale: const Locale('ar'), // اللغة الافتراضية
      supportedLocales: const [
        Locale('ar'), // العربية
        Locale('en'), // الإنجليزية (اختياري، تحسباً لاحتياجها لاحقاً)
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      
      builder: (context, child) {
        return GlobalSearchGestureWrapper(
          child: child ?? const SizedBox.shrink(),
        );
      },

      home: SplashPage(),
    );
  }
}