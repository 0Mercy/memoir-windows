import 'dart:convert';
import 'dart:io';

import '../../../core/security/memo_cipher.dart';
import '../domain/memo_repository.dart';
import 'shared_preferences_memo_store.dart';

/// A single authenticated snapshot holds both notes and the incremental sync
/// cursor. The adjacent lock also covers read-modify-write across processes.
class LocalMemoRepository extends MemoRepository {
  LocalMemoRepository({required this.file, required this.cipher, this.legacy});
  final File file;
  final MemoCipher cipher;
  final SharedPreferencesMemoStore? legacy;

  @override
  Future<T> access<T>(
    T Function(MemoLibrary) action, {
    required bool write,
  }) async {
    await file.parent.create(recursive: true);
    final lock = await File('${file.path}.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final exists = await file.exists();
      final library = exists ? await _read(file) : await _migrate();
      final result = action(library);
      if (write || !exists) await _persist(library);
      final old = legacy;
      if (old != null && !old.migrated) await old.markMigrated();
      return result;
    } finally {
      await lock.close();
    }
  }

  Future<MemoLibrary> _read(File source) async {
    final json = await cipher.decrypt(await source.readAsString(), format: 2);
    return MemoLibrary.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }

  Future<MemoLibrary> _migrate() async {
    final old = legacy;
    if (old == null) return MemoLibrary();
    if (old.migrated) throw const MemoStorageException('加密文件缺失，已停止载入旧副本');
    final state = MemoLibrary(initialized: old.hasLegacyData);
    for (final memo in await old.listMemos()) {
      state.records[memo.id] = memo.copyWith(
        syncMeta: memo.syncMeta.copyWith(pendingSync: true, remoteVersion: 0),
      );
    }
    for (final id in await old.listPendingDeletedMemoIds()) {
      // An interrupted legacy delete may have queued an ID before removing
      // the note. Preserve the readable note in that case.
      state.records.putIfAbsent(id, () => tombstone(id, 'legacy'));
    }
    return state;
  }

  Future<void> _persist(MemoLibrary state) async {
    final temp = File('${file.path}.next');
    final json = jsonEncode(state.toJson());
    final encrypted = await cipher.encrypt(json, format: 2);
    await temp.writeAsString(encrypted, flush: true);
    final verified = await cipher.decrypt(await temp.readAsString(), format: 2);
    if (verified != json) throw const MemoStorageException('备忘录文件写入校验失败');
    await temp.rename(file.path);
  }
}
