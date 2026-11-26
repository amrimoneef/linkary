import 'package:shared_preferences/shared_preferences.dart';

class ModemFirmwareLocalStorage {
  static const String _snoozePrefix = 'modem_firmware_snooze_until_';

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
}
