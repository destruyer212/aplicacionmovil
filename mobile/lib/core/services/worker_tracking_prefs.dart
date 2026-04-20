import 'package:shared_preferences/shared_preferences.dart';

/// Persiste la intencion del trabajador de mantener el seguimiento activo
/// para poder reintentar si el sistema mata el proceso.
class WorkerTrackingPrefs {
  WorkerTrackingPrefs._();

  static String _key(String userId) => 'worker_tracking_desired_$userId';

  static Future<void> setDesired(String userId, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(userId), value);
  }

  static Future<bool> isDesired(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(userId)) ?? false;
  }
}
