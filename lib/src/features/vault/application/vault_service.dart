import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:uuid/uuid.dart';

import '../domain/vault_entry.dart';
import '../domain/vault_ports.dart';
import '../infrastructure/vault_cipher.dart';

enum VaultAccessMode { empty, device, password }

/// One page owns one session. No reference to a note, account, or sync engine.
class VaultService {
  VaultService(this._storage, this._platform, {VaultCipher? cipher})
    : _cipher = cipher ?? VaultCipher();

  final VaultStorage _storage;
  final VaultPlatform _platform;
  final VaultCipher _cipher;
  VaultKey? _key;
  Uint8List? _sealed;
  List<VaultEntry> _entries = const [];
  int _generation = 0;
  bool _busy = false;
  static const _locked = VaultException('密码库已锁定，请重新解锁。');
  static const _missing = VaultException('未找到密码库，请检查本机文件。');

  List<VaultEntry> get entries => _entries;
  bool get unlocked => _key != null;
  bool get passwordRequired =>
      _sealed != null && !VaultCipher.isDevice(_sealed!);

  Future<VaultAccessMode> accessMode() async {
    final data = await _storage.read();
    if (data == null) return VaultAccessMode.empty;
    return VaultCipher.isDevice(data)
        ? VaultAccessMode.device
        : VaultAccessMode.password;
  }

  Future<bool> exists() async => await _storage.read() != null;
  Future<void> protectWindow(bool active) => _platform.protectWindow(active);

  static const minPasswordLength = 6;
  static const maxPasswordLength = 256;

  static String? passwordError(String password) {
    if (password.trim().runes.length < minPasswordLength ||
        password.runes.length > maxPasswordLength) {
      return '主密码需要 $minPasswordLength 至 $maxPasswordLength 个字符。';
    }
    return null;
  }

  void lock() {
    _generation++;
    _key?.destroy();
    _key = null;
    _entries = const [];
    _sealed = null;
  }

  void _check(int generation) {
    if (_generation != generation) throw _locked;
  }

  Future<T> _run<T>(Future<T> Function(int generation) action) async {
    if (_busy) throw const VaultException('正在处理，请稍候。');
    _busy = true;
    final generation = _generation;
    try {
      final result = await action(generation);
      _check(generation);
      return result;
    } on VaultException {
      rethrow;
    } catch (_) {
      throw const VaultException('操作未完成。请检查文件权限、可用空间或稍后重试。');
    } finally {
      _busy = false;
    }
  }

  FaceVault? get _face =>
      _platform is FaceVault ? _platform as FaceVault : null;
  Future<FaceStatus> faceStatus() async {
    try {
      return await _face?.faceStatus() ?? FaceStatus.unsupported;
    } catch (_) {
      return FaceStatus.unavailable;
    }
  }

  static const _faceError = VaultException('面容 ID 验证未完成，请重试或使用主密码。');

  Future<void> setFaceID(bool enabled) => _run((generation) async {
    if (!unlocked || !passwordRequired || _face == null) throw _locked;
    final bytes = enabled ? _key!.copyForFaceID() : null;
    try {
      await _face!.setFaceKey(bytes);
      if (enabled && generation != _generation) await _face!.setFaceKey(null);
      _check(generation);
    } catch (_) {
      throw _faceError;
    } finally {
      bytes?.fillRange(0, bytes.length, 0);
    }
  });

  Future<void> unlockFaceID() => _run((generation) async {
    if (unlocked || _face == null) throw _faceError;
    final data = await _storage.read() ?? (throw _missing);
    _check(generation);
    if (VaultCipher.isDevice(data)) throw _faceError;
    final Uint8List bytes;
    try {
      bytes = await _face!.faceKey();
    } catch (_) {
      throw _faceError;
    }
    _check(generation);
    // The channel owns its read-only buffer. fromFaceKey copies it into a
    // destroyable session key, cleared on lock or if authentication fails.
    VaultKey? key;
    try {
      key = _cipher.fromFaceKey(data, bytes);
      final records = await key.open(data);
      _check(generation);
      _publish(key, data, records);
    } catch (_) {
      key?.destroy();
      _check(generation);
      throw const VaultException('已通过面容 ID，但无法打开密码库。请先使用主密码解锁。');
    }
  });

  Future<void> unlock(String password) => _unlock(password);
  Future<void> openDevice() => _unlock(null);

  Future<T> _withDeviceKey<T>(
    int generation,
    Future<T> Function(Uint8List) work, {
    required bool create,
  }) async {
    final bytes = await _storage.deviceKey(create: create, expected: _sealed);
    try {
      _check(generation);
      return await work(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Future<void> _unlock(String? password) => _run((generation) async {
    if (unlocked) throw const VaultException('请先锁定密码库。');
    final data = await _storage.read() ?? (throw _missing);
    _check(generation);
    final key = password == null
        ? await _withDeviceKey(
            generation,
            (bytes) => _cipher.unwrapDevice(data, bytes),
            create: false,
          )
        : await _cipher.unwrap(data, password);
    try {
      _check(generation);
      final records = await key.open(data);
      _check(generation);
      _publish(key, data, records);
    } catch (_) {
      key.destroy();
      rethrow;
    }
  });

  void _publish(VaultKey key, Uint8List data, List<VaultEntry> records) {
    if (!identical(_key, key)) _key?.destroy();
    _key = key;
    _sealed = data;
    _entries = List.unmodifiable(records);
  }

  Future<void> _write(
    int generation,
    List<VaultEntry> records, {
    VaultKey? newKey,
  }) async {
    final key = newKey ?? _key ?? (throw _locked);
    final expected = _sealed;
    _check(generation);
    final encrypted = await key.seal(records);
    _check(generation);
    await _storage.replace(expected, encrypted);
    _check(generation);
    _publish(key, encrypted, records);
  }

  Future<void> _initialize(
    int generation,
    String? password,
    List<VaultEntry> entries,
  ) async {
    final problem = password == null ? null : passwordError(password);
    if (problem != null) throw VaultException(problem);
    _check(generation);
    final key = password == null
        ? await _withDeviceKey(generation, _cipher.newDeviceKey, create: true)
        : await _cipher.newKey(password);
    try {
      await _write(generation, entries, newKey: key);
    } catch (_) {
      key.destroy();
      rethrow;
    }
  }

  Future<void> create([String? password]) => _run((generation) async {
    if (unlocked || await exists()) throw const VaultException('本机已有密码库，无法覆盖。');
    await _initialize(generation, password, const []);
  });

  Future<void> enablePassword(String password) => _run((generation) async {
    if (!unlocked || passwordRequired) throw _locked;
    await _initialize(generation, password, _entries);
  });

  Future<void> disablePassword(String previous) =>
      _replacePassword(previous, null);

  Future<void> changePassword(String previous, String next) =>
      _replacePassword(previous, next);

  Future<void> _replacePassword(String previous, String? next) =>
      _run((generation) async {
        final data = _sealed ?? (throw _locked);
        if (previous == next) throw const VaultException('新主密码与原主密码相同。');
        final check = await _cipher.unwrap(data, previous);
        check.destroy();
        _check(generation);
        await _face?.setFaceKey(null);
        await _initialize(generation, next, _entries);
      });

  Future<void> save(VaultEntry entry) => _run((generation) async {
    final updated = _entries.toList();
    final index = updated.indexWhere((e) => e.id == entry.id);
    if (index < 0) {
      updated.insert(0, entry);
    } else {
      updated[index] = entry;
    }
    await _write(generation, updated);
  });

  Future<void> delete(VaultEntry entry) => _run((generation) async {
    if (!_entries.contains(entry)) throw const VaultException('记录已变化，请重新选择。');
    await _write(generation, _entries.where((e) => e != entry).toList());
  });

  Future<void> copy(VaultField field) async {
    if (!unlocked || !_entries.any((e) => e.fields.contains(field))) {
      throw _locked;
    }
    try {
      await _platform.copyField(field.value);
    } catch (_) {
      throw const VaultException('复制失败，请检查剪贴板权限。');
    }
  }

  Future<bool> exportBackup({String? backupPassword}) =>
      _run((generation) async {
        final bytes = _sealed ?? (throw _locked);
        if (!listEquals(await _storage.read(), bytes)) {
          throw const VaultException('本机文件已变化，请重新解锁后再备份。');
        }
        _check(generation);
        if (passwordRequired) {
          return _platform.saveBackup(Uint8List.fromList(bytes));
        }
        if (backupPassword == null) throw const VaultException('请设置备份密码。');
        final problem = passwordError(backupPassword);
        if (problem != null) {
          throw VaultException(problem.replaceAll('主密码', '备份密码'));
        }
        final backupKey = await _cipher.newKey(backupPassword);
        try {
          _check(generation);
          final portable = await backupKey.seal(_entries);
          _check(generation);
          return await _platform.saveBackup(portable);
        } finally {
          backupKey.destroy();
        }
      });

  Future<Uint8List?> pickBackup() => _run((generation) async {
    final data = await _platform.pickBackup();
    if (data != null && (data.isEmpty || data.length > maxVaultSize)) {
      throw const VaultException('请选择不超过 8 MiB 的 Memoir 加密备份。');
    }
    return data;
  });

  /// A new device gets a fresh vault key. An existing device keeps its key,
  /// all existing entries, and independent copies of divergent records.
  Future<int> importBackup(
    Uint8List data,
    String password, {
    required bool restore,
    bool keepPassword = true,
  }) => _run((generation) async {
    if (restore) {
      if (unlocked || await exists()) {
        throw const VaultException('本机已有密码库，请解锁后导入。');
      }
    } else if (!unlocked) {
      throw _locked;
    }
    _check(generation);
    final backupKey = await _cipher.unwrap(data, password);
    late final List<VaultEntry> incoming;
    try {
      _check(generation);
      incoming = await backupKey.open(data);
    } finally {
      backupKey.destroy();
    }
    _check(generation);
    if (restore) {
      await _initialize(generation, keepPassword ? password : null, incoming);
      return incoming.length;
    }
    final merged = _entries.toList();
    final ids = merged.map((e) => e.id).toSet();
    final seen = HashSet<VaultEntry>(
      equals: (a, b) => a.sameContent(b),
      hashCode: (e) => e.contentHash,
    )..addAll(merged);
    final originalCount = merged.length;
    for (final entry in incoming) {
      if (!seen.add(entry)) continue;
      final copy = ids.contains(entry.id)
          ? entry.copyWith(id: const Uuid().v4(), importedCopy: true)
          : entry;
      ids.add(copy.id);
      merged.add(copy);
    }
    final added = merged.length - originalCount;
    if (added > 0) await _write(generation, merged);
    return added;
  });
}
