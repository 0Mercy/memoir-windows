import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:uuid/uuid.dart';

import '../../../core/security/secure_key_store.dart';
import '../domain/vault_ports.dart';

Uint8List _randomKey() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
}

const _unavailable = VaultException('无法读取密码库的本机密钥。请检查系统安全存储，保留原文件和备份。');

const _stale = VaultException('密码库已在别处更改，请锁定后重新打开。');
const _invalid = VaultException('无法读取密码库。请保留原文件并检查备份。');

class FileVaultStorage implements VaultStorage {
  FileVaultStorage(this.file, {required this.keys});
  final SecureKeyStore keys;
  static const _slot = 'memoir.vault.device.v1';
  final File file;

  @override
  Future<Uint8List?> read() async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) throw _invalid;
    final handle = await file.open();
    try {
      final size = await handle.length();
      if (size <= 0 || size > maxVaultSize) throw _invalid;
      final data = await handle.read(size);
      if (data.length != size) throw _invalid;
      return data;
    } finally {
      await handle.close();
    }
  }

  Future<T> _exclusive<T>(
    Uint8List? expected,
    Future<T> Function() work,
  ) async {
    await file.parent.create(recursive: true);
    final lock = await File('${file.path}.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      if (!listEquals(await read(), expected)) throw _stale;
      return await work();
    } finally {
      await lock.close();
    }
  }

  @override
  Future<Uint8List> deviceKey({
    required bool create,
    Uint8List? expected,
  }) async {
    try {
      Future<Uint8List> load() async {
        var value = await keys.read(_slot);
        if (value == null && create) {
          final bytes = _randomKey();
          value = base64Encode(bytes);
          bytes.fillRange(0, bytes.length, 0);
          await keys.write(_slot, value);
          if (await keys.read(_slot) != value) throw _unavailable;
        }
        if (value == null) throw _unavailable;
        final bytes = base64Decode(value);
        if (bytes.length != 32) throw _unavailable;
        return bytes;
      }

      return create ? await _exclusive(expected, load) : await load();
    } on VaultException {
      rethrow;
    } catch (_) {
      throw _unavailable;
    }
  }

  @override
  Future<void> replace(Uint8List? expected, Uint8List encrypted) async {
    if (encrypted.isEmpty || encrypted.length > maxVaultSize) throw _invalid;
    await _exclusive(expected, () async {
      final temp = File('${file.path}.${const Uuid().v4()}.tmp');
      await temp.create(exclusive: true);
      try {
        await temp.writeAsBytes(encrypted, flush: true);
        if (!listEquals(encrypted, await temp.readAsBytes())) throw _invalid;
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    });
  }
}

/// Isolated UI preview and tests. It never opens a real library.
class MemoryVaultStorage implements VaultStorage {
  Uint8List? _data;
  Uint8List? _device;
  @override
  Future<Uint8List> deviceKey({
    required bool create,
    Uint8List? expected,
  }) async {
    if (create) {
      if (!listEquals(_data, expected)) throw _stale;
      _device ??= _randomKey();
    }
    return Uint8List.fromList(_device ?? (throw _unavailable));
  }

  @override
  Future<Uint8List?> read() async =>
      _data == null ? null : Uint8List.fromList(_data!);

  @override
  Future<void> replace(Uint8List? expected, Uint8List encrypted) async {
    if (!listEquals(expected, _data)) throw _stale;
    _data = Uint8List.fromList(encrypted);
  }
}
