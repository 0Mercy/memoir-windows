import 'package:flutter/services.dart';

enum LoginStatus { enabled, disabled, missing, approval, unsupported }

/// Query the OS, including after the user returns from System Settings.
/// Never register an item on startup or infer success from a saved preference.
class LoginItem {
  const LoginItem();
  static const _channel = MethodChannel('memoir/login');

  Future<LoginStatus> status() => _request('status');
  Future<LoginStatus> setEnabled(bool enabled) => _request('set', enabled);
  Future<void> openSettings() => _channel.invokeMethod<void>('settings');

  Future<LoginStatus> _request(String method, [bool? enabled]) async {
    final value = await _channel.invokeMethod<String>(method, enabled);
    if (value == null) throw StateError('无法读取登录项');
    return LoginStatus.values.byName(value);
  }
}
