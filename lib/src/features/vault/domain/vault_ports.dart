import 'dart:typed_data';

const maxVaultSize = 8 * 1024 * 1024;

class VaultException implements Exception {
  const VaultException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class VaultStorage {
  Future<Uint8List?> read();

  /// Returns a disposable copy of the local wrapping key. Provisioning must
  /// check the current snapshot and must never happen during an unlock.
  Future<Uint8List> deviceKey({required bool create, Uint8List? expected});

  /// Reject a stale editor or a second creator instead of overwriting data.
  Future<void> replace(Uint8List? expected, Uint8List encrypted);
}

/// Only sealed bytes cross the file-picker boundary. The clipboard receives
/// one explicitly chosen field, never an entry, master password or key.
abstract interface class VaultPlatform {
  Future<Uint8List?> pickBackup();
  Future<bool> saveBackup(Uint8List encrypted);
  Future<void> copyField(String value);
  Future<void> protectWindow(bool active);
}

enum FaceStatus { unsupported, unavailable, available, enabled }

abstract interface class FaceVault {
  Future<FaceStatus> faceStatus();
  Future<void> setFaceKey(Uint8List? key);
  Future<Uint8List> faceKey();
}
