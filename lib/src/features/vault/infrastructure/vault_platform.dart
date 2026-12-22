import 'dart:io';
import 'package:flutter/services.dart';

import '../domain/vault_ports.dart';

class NativeVaultPlatform implements VaultPlatform, FaceVault {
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

  @override
  Future<FaceStatus> faceStatus() async {
    if (!Platform.isIOS) return FaceStatus.unsupported;
    final value = await _channel.invokeMethod<String>('faceStatus');
    return FaceStatus.values.byName(value!);
  }

  @override
  Future<void> setFaceKey(Uint8List? key) async {
    if (!Platform.isIOS && key == null) return;
    final ok = await _channel.invokeMethod<bool>(
      key == null ? 'faceDisable' : 'faceEnable',
      key,
    );
    if (ok != true) throw const VaultException('无法更新面容 ID 设置。');
  }

  @override
  Future<Uint8List> faceKey() async =>
      (await _channel.invokeMethod<Uint8List>('faceUnlock'))!;
}
