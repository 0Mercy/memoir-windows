import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../domain/memo_image.dart';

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
      final before = write
          ? {
              for (final r in library.records.values)
                if (r.photo != null) r.id,
            }
          : const <String>{};
      final result = action(library);
      if (write || !exists) {
        // Commit immutable media first. An interrupted write cannot leave a
        // committed note pointing to a partially written image.
        for (final record in library.records.values) {
          final image = record.photo;
          if (image == null) continue;
          if (image.bytes != null) {
            await _writeImage(image);
          } else if (!before.contains(image.id)) {
            // An undo can revive a lazy reference after its file was removed.
            // Never commit a new index entry without verifying the payload.
            await _writeImage(MemoImage.data(image.id, await image.read()));
          }
        }
        await _persist(library);
        for (final id in before) {
          if (library.records[id]?.photo != null) continue;
          final previous = _imageFile(id);
          try {
            if (await previous.exists()) await previous.delete();
          } on FileSystemException {
            /* A failed cleanup cannot undo the committed snapshot. */
          }
        }
      }
      final old = legacy;
      if (old != null && !old.migrated) await old.markMigrated();
      return result;
    } finally {
      await lock.close();
    }
  }

  Future<MemoLibrary> _read(File source) async {
    final json = await cipher.decrypt(await source.readAsString(), format: 2);
    return MemoLibrary.fromJson(
      jsonDecode(json) as Map<String, dynamic>,
      loadImage: _readImage,
    );
  }

  File _imageFile(String id) {
    if (!MemoImage.validId.hasMatch(id)) throw const FormatException();
    return File('${file.path}.images/$id.enc');
  }

  Future<Uint8List> _readImage(String id) async {
    final clear = await cipher.decrypt(
      await _imageFile(id).readAsString(),
      format: 3,
    );
    if (!clear.startsWith('$id:')) throw const MemoStorageException('图片验证失败');
    final bytes = base64Decode(clear.substring(id.length + 1));
    if (!MemoImage.supported(bytes)) throw const MemoStorageException('图片格式错误');
    return bytes;
  }

  Future<void> _writeImage(MemoImage image) async {
    final dest = _imageFile(image.id);
    final clear = '${image.id}:${base64Encode(image.bytes!)}';
    if (await dest.exists()) {
      if (await cipher.decrypt(await dest.readAsString(), format: 3) != clear) {
        throw const MemoStorageException('图片内容不一致，已保留原件');
      }
      return;
    }
    await dest.parent.create(recursive: true);
    final tmp = File('${dest.path}.next');
    await tmp.writeAsString(
      await cipher.encrypt(clear, format: 3),
      flush: true,
    );
    if (await cipher.decrypt(await tmp.readAsString(), format: 3) != clear) {
      throw const MemoStorageException('图片写入验证失败');
    }
    await tmp.rename(dest.path);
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
    final json = jsonEncode(state.toJson(external: true));
    final encrypted = await cipher.encrypt(json, format: 2);
    await temp.writeAsString(encrypted, flush: true);
    final verified = await cipher.decrypt(await temp.readAsString(), format: 2);
    if (verified != json) throw const MemoStorageException('备忘录文件写入校验失败');
    await temp.rename(file.path);
  }
}
