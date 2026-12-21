import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:uuid/uuid.dart';

import '../domain/vault_ports.dart';

const _stale = VaultException('密码库已在别处更改，请锁定后重新打开。');
const _invalid = VaultException('无法读取密码库。请保留原文件并检查备份。');

class FileVaultStorage implements VaultStorage {
  FileVaultStorage(this.file);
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

  @override
  Future<void> replace(Uint8List? expected, Uint8List encrypted) async {
    if (encrypted.isEmpty || encrypted.length > maxVaultSize) throw _invalid;
    await file.parent.create(recursive: true);
    final lock = await File('${file.path}.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      if (!listEquals(await read(), expected)) throw _stale;
      final temp = File('${file.path}.${const Uuid().v4()}.tmp');
      await temp.create(exclusive: true);
      try {
        await temp.writeAsBytes(encrypted, flush: true);
        if (!listEquals(encrypted, await temp.readAsBytes())) throw _invalid;
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    } finally {
      await lock.close();
    }
  }
}

/// Isolated UI preview and tests. It never opens a real library.
class MemoryVaultStorage implements VaultStorage {
  Uint8List? _data;
  @override
  Future<Uint8List?> read() async =>
      _data == null ? null : Uint8List.fromList(_data!);

  @override
  Future<void> replace(Uint8List? expected, Uint8List encrypted) async {
    if (!listEquals(expected, _data)) throw _stale;
    _data = Uint8List.fromList(encrypted);
  }
}
