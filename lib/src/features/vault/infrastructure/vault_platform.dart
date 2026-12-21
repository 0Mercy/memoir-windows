import 'package:flutter/services.dart';

import '../domain/vault_ports.dart';

class NativeVaultPlatform implements VaultPlatform {
  const NativeVaultPlatform();
  static const _channel = MethodChannel('memoir/vault');

  @override
  Future<Uint8List?> pickBackup() =>
      _channel.invokeMethod<Uint8List>('openBackup');

  @override
  Future<bool> saveBackup(Uint8List encrypted) async =>
      await _channel.invokeMethod<bool>('saveBackup', encrypted) ?? false;

  @override
  Future<void> copyField(String value) =>
      _channel.invokeMethod<void>('copy', value);

  @override
  Future<void> protectWindow(bool active) =>
      _channel.invokeMethod<void>('protect', active);
}
