import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class DeviceIdStore {
  DeviceIdStore(this._preferences);

  static const String _deviceIdKey = 'app.device_id';

  final SharedPreferences _preferences;

  Future<String> getOrCreate() async {
    final String? existing = _preferences.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final String deviceId = const Uuid().v4();
    await _preferences.setString(_deviceIdKey, deviceId);
    return deviceId;
  }
}
