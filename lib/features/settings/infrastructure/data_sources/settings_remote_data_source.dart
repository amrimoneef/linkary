import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:get/get.dart';
import '../../../../features/dashboard/presentation/controllers/dashboard_controller.dart';
import '../../../../features/modem_auth/presentation/controllers/auth_controller.dart';
import '../models/modem_info_model.dart';
import '../models/wifi_settings_model.dart';

abstract class SettingsRemoteDataSource {
  Future<WifiSettingsModel> fetchWifiSettings();
  Future<bool> saveWifiSettings(String ssid, String password, bool isWifiEnabled, bool isBroadcastEnabled,
      int maxClients, String channel, String encryption);
  Future<bool> changeAdminPassword(String newPassword);
  Future<ModemInfoModel> fetchModemInfo();
}

class SettingsRemoteDataSourceImpl implements SettingsRemoteDataSource {
  final http.Client client;
  final String baseUrl = 'http://mobile.router'; // http://192.168.8.1 أو
  final String? Function()? sessionIdProvider;

  SettingsRemoteDataSourceImpl({
    required this.client,
    this.sessionIdProvider,
  });

  String? _resolveSessionId() {
    if (sessionIdProvider != null) {
      return sessionIdProvider!();
    }
    return Get.find<AuthController>().currentUser?.sessionId;
  }

  bool _isSessionExpiredBody(int statusCode, String body) {
    if (statusCode == 401) return true;
    final lower = body.toLowerCase().replaceAll(' ', '');
    return lower.contains('sessionnoexist') ||
        lower.contains('sessionfail') ||
        lower.contains('authorizationisnotok') ||
        lower.contains('anotheruser') ||
        lower.contains('login.html');
  }

  @override
  Future<WifiSettingsModel> fetchWifiSettings() async {
    final sessionId = Get.find<AuthController>().currentUser?.sessionId;
    if (sessionId == null || sessionId.isEmpty) throw Exception('الجلسة منتهية.');

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    // مسار الـ GET الذي التقطته تماماً
    final url = '$baseUrl/api.cgi?path=wireless&method=wifi_get_detail&timeout=20&_=$timestamp';

    final response = await client.get(
      Uri.parse(url),
      headers: {
        'Accept': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Cookie': 'CGISID=$sessionId',
      },
    );

    if (response.statusCode != 200 || response.body.isEmpty) {
      throw Exception('فشل الاتصال بالمودم.');
    }

    // حماية الجلسة
    if (response.body.contains("session no exist")) {
      throw Exception('SESSION_EXPIRED');
    }

    return WifiSettingsModel.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> saveWifiSettings(
      String ssid, String password, bool isWifiEnabled, bool isBroadcastEnabled,
      int maxClients, String channel, String encryption) async {

    final sessionId = Get.find<AuthController>().currentUser?.sessionId;
    if (sessionId == null) throw Exception('الجلسة منتهية.');

    final url = '$baseUrl/api.cgi?path=wireless&method=wifi_set_2.4g&timeout=20';

    final payload = {
      "wifi_device": "0",
      "wifi_if_24G": {
        "switch": isWifiEnabled ? "on" : "off",
        "channel": channel,
        "ssid": ssid,
        "encryption": encryption,
        "key": password,
        "hidden": isBroadcastEnabled ? "0" : "1",
        "maxassoc": maxClients.toString(),
      }
    };

    final response = await client.post(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Cookie': 'CGISID=$sessionId',
      },
      body: jsonEncode(payload),
    );

    final data = jsonDecode(response.body);
    return data['wireless']?['setting_response'] == 'OK';
  }

  // ➕ دالة تغيير كلمة مرور المودم (الإدمن)
  @override
  Future<bool> changeAdminPassword(String newPassword) async {
    final sessionId = Get.find<AuthController>().currentUser?.sessionId;
    if (sessionId == null) throw Exception('الجلسة منتهية.');

    final url = '$baseUrl/api.cgi?path=account&method=set_info&timeout=20';

    final payload = {
      "type": "admin",
      "password": newPassword
    };

    final response = await client.post(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Cookie': 'CGISID=$sessionId',
        'reset_time': '1',
      },
      body: jsonEncode(payload),
    );

    final data = jsonDecode(response.body);
    return data['result'] == 0;
  }

  @override
  Future<ModemInfoModel> fetchModemInfo() async {
    final sessionId = _resolveSessionId();
    if (sessionId == null || sessionId.isEmpty) {
      throw Exception('SESSION_EXPIRED');
    }

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final headers = {
      'Accept': 'application/json, text/javascript, */*; q=0.01',
      'X-Requested-With': 'XMLHttpRequest',
      'Cookie': 'CGISID=$sessionId',
    };

    final deviceInfoFuture = client
        .get(
          Uri.parse('$baseUrl/api.cgi?path=router&method=get_device_info&timeout=20&_=$timestamp'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 12));

    final versionFuture = client
        .get(
          Uri.parse('$baseUrl/api.cgi?path=version&method=get_ww_version&timeout=20&_=$timestamp'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 12));

    final results = await Future.wait([
      deviceInfoFuture.then<http.Response?>((r) => r).catchError((_) => null),
      versionFuture.then<http.Response?>((r) => r).catchError((_) => null),
    ]);

    final deviceResp = results[0];
    final versionResp = results[1];

    if ((deviceResp != null && _isSessionExpiredBody(deviceResp.statusCode, deviceResp.body)) ||
        (versionResp != null && _isSessionExpiredBody(versionResp.statusCode, versionResp.body))) {
      throw Exception('SESSION_EXPIRED');
    }

    Map<String, dynamic> deviceJson = const {};
    if (deviceResp != null && deviceResp.statusCode == 200 && deviceResp.body.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(deviceResp.body);
        if (decoded is Map<String, dynamic>) {
          deviceJson = decoded;
        }
      } catch (_) {}
    }

    Map<String, dynamic> versionJson = const {};
    if (versionResp != null && versionResp.statusCode == 200 && versionResp.body.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(versionResp.body);
        if (decoded is Map<String, dynamic>) {
          versionJson = decoded;
        }
      } catch (_) {}
    }

    if (deviceJson.isEmpty && versionJson.isEmpty) {
      throw Exception('تعذر قراءة معلومات المودم. تأكد من اتصالك بشبكة المودم.');
    }

    String fallbackImei = '';
    String networkName = '';
    String networkType = '';
    String ipv4Ip = '';
    String phoneNumber = '';
    int batteryCapacity = -1;
    bool isCharging = false;
    bool isDataConnected = false;

    try {
      if (Get.isRegistered<DashboardController>()) {
        final dash = Get.find<DashboardController>().dashboardData.value;
        if (dash != null) {
          fallbackImei = dash.imei;
          networkName = dash.networkName;
          networkType = dash.networkType;
          ipv4Ip = dash.ipv4Ip;
          phoneNumber = dash.phoneNumber;
          batteryCapacity = dash.batteryCapacity;
          isCharging = dash.isCharging;
          isDataConnected = dash.isDataConnected;
        }
      }
    } catch (_) {}

    return ModemInfoModel.fromApiResponses(
      deviceJson: deviceJson,
      versionJson: versionJson,
      fallbackImei: fallbackImei,
      networkName: networkName,
      networkType: networkType,
      ipv4Ip: ipv4Ip,
      phoneNumber: phoneNumber,
      batteryCapacity: batteryCapacity,
      isCharging: isCharging,
      isDataConnected: isDataConnected,
    );
  }
}