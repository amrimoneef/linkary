import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ModemFirmwareLocalStorage {
  static const String _snoozePrefix = 'modem_firmware_snooze_until_';
  static const String _pendingReportsKey = 'modem_firmware_pending_reports';
  static const int _maxPendingReports = 15;

  final SharedPreferences sharedPreferences;

  ModemFirmwareLocalStorage({required this.sharedPreferences});

  Future<bool> isSnoozed(String snoozeKey) async {
    final untilMillis = sharedPreferences.getInt('$_snoozePrefix$snoozeKey');
    if (untilMillis == null) return false;
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    if (nowMillis >= untilMillis) {
      await sharedPreferences.remove('$_snoozePrefix$snoozeKey');
      return false;
    }
    return true;
  }

  Future<void> snoozeRelease(String snoozeKey, int hours) async {
    final effectiveHours = hours > 0 ? hours : 24;
    final until = DateTime.now().add(Duration(hours: effectiveHours));
    await sharedPreferences.setInt('$_snoozePrefix$snoozeKey', until.millisecondsSinceEpoch);
  }

  Future<void> clearSnooze(String snoozeKey) async {
    await sharedPreferences.remove('$_snoozePrefix$snoozeKey');
  }

  Future<List<Map<String, dynamic>>> getPendingReports() async {
    final raw = sharedPreferences.getString(_pendingReportsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> enqueuePendingReport({
    required String sourceHost,
    required Map<String, dynamic> payload,
  }) async {
    final list = await getPendingReports();
    final releaseId = payload['release_id'];
    final status = payload['status'];

    list.removeWhere(
      (item) =>
          item['source_host'] == sourceHost &&
          item['payload'] is Map &&
          (item['payload'] as Map)['release_id'] == releaseId &&
          (item['payload'] as Map)['status'] == status,
    );

    list.add({
      'source_host': sourceHost,
      'payload': payload,
    });

    if (list.length > _maxPendingReports) {
      list.removeRange(0, list.length - _maxPendingReports);
    }

    await savePendingReports(list);
  }

  Future<void> savePendingReports(List<Map<String, dynamic>> entries) async {
    if (entries.isEmpty) {
      await sharedPreferences.remove(_pendingReportsKey);
      return;
    }
    await sharedPreferences.setString(_pendingReportsKey, jsonEncode(entries));
  }
}
