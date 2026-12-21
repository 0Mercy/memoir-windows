import 'dart:convert';

import 'package:secure_memo_app/src/features/memos/domain/memo.dart';
import 'package:secure_memo_app/src/core/security/memo_cipher.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MemoStorageException implements Exception {
  const MemoStorageException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SharedPreferencesMemoStore {
  SharedPreferencesMemoStore({
    required this._preferences,
    required this._cipher,
  });

  static const String _legacyMemosKey = 'memo_store.memos';
  static const String _encryptedMemosKey = 'memo_store.encrypted_memos.v1';
  static const String _pendingDeletedMemosKey =
      'memo_store.pending_deleted_ids';

  final SharedPreferences _preferences;
  final MemoCipher _cipher;

  Future<void> saveMemo(Memo memo) async {
    final List<Memo> memos = await listMemos();
    final int index = memos.indexWhere((Memo item) => item.id == memo.id);
    if (index >= 0) {
      memos[index] = memo;
    } else {
      memos.add(memo);
    }

    await _persist(memos);
  }

  Future<List<Memo>> listMemos() async {
    if (_preferences.containsKey(_legacyMemosKey)) await _preferences.reload();
    final String? encrypted = _preferences.getString(_encryptedMemosKey);
    final String? legacy = _preferences.getString(_legacyMemosKey);
    if (encrypted != null) {
      final records = _decodeAndSort(await _cipher.decrypt(encrypted));
      // A restart may have interrupted the previous migration between
      // verification and cleanup. Never discard an unverified second copy.
      if (legacy != null) {
        final old = legacy.isEmpty ? <Memo>[] : _decodeAndSort(legacy);
        if (jsonEncode(records) != jsonEncode(old)) {
          throw const MemoStorageException('旧版数据与加密副本不一致，已保留两份数据');
        }
        await _removeVerifiedPlaintext();
      }
      return records;
    }

    if (legacy == null) return <Memo>[];

    final List<Memo> memos = legacy.isEmpty ? <Memo>[] : _decodeAndSort(legacy);
    await _persist(memos);
    await _removeVerifiedPlaintext();
    return memos;
  }

  Future<void> _removeVerifiedPlaintext() async {
    final removed = await _preferences.remove(_legacyMemosKey);
    await _preferences.reload();
    if (!removed || _preferences.containsKey(_legacyMemosKey)) {
      throw const MemoStorageException('旧版明文清理失败');
    }
  }

  List<Memo> _decodeAndSort(String raw) {
    final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
    final List<Memo> memos = decoded
        .map((dynamic item) => Memo.fromJson(item as Map<String, dynamic>))
        .toList();
    if (memos.map((m) => m.id).toSet().length != memos.length) {
      throw const MemoStorageException('旧版数据存在重复 ID');
    }
    memos.sort((Memo a, Memo b) => b.updatedAt.compareTo(a.updatedAt));
    return memos;
  }

  Future<List<Memo>> searchMemos(String query) async {
    final String keyword = query.trim().toLowerCase();
    final List<Memo> memos = await listMemos();
    return memos.where((Memo memo) {
      final String haystack = '${memo.title}\n${memo.content}'.toLowerCase();
      return haystack.contains(keyword);
    }).toList();
  }

  Future<Memo?> getMemoById(String id) async {
    final List<Memo> memos = await listMemos();
    for (final Memo memo in memos) {
      if (memo.id == id) {
        return memo;
      }
    }
    return null;
  }

  Future<void> deleteMemo(String id) async {
    final List<Memo> memos = await listMemos();
    memos.removeWhere((Memo memo) => memo.id == id);
    await _persist(memos);
  }

  Future<List<String>> listPendingDeletedMemoIds() async {
    return _preferences.getStringList(_pendingDeletedMemosKey) ?? <String>[];
  }

  Future<void> enqueueDeletedMemo(String id) async {
    final List<String> ids = await listPendingDeletedMemoIds();
    if (!ids.contains(id)) {
      ids.add(id);
      await _preferences.setStringList(_pendingDeletedMemosKey, ids);
    }
  }

  Future<void> markDeletedMemoSynced(String id) async {
    final List<String> ids = await listPendingDeletedMemoIds();
    ids.remove(id);
    await _preferences.setStringList(_pendingDeletedMemosKey, ids);
  }

  Future<void> _persist(List<Memo> memos) async {
    final String clearText = jsonEncode(
      memos.map((m) => {...m.toJson(), 'title': m.title}).toList(),
    );
    final String encrypted = await _cipher.encrypt(clearText);
    final bool stored = await _preferences.setString(
      _encryptedMemosKey,
      encrypted,
    );
    if (!stored) {
      throw const MemoStorageException('本地加密备忘录写入失败');
    }

    await _preferences.reload();
    final String? persisted = _preferences.getString(_encryptedMemosKey);
    if (persisted == null || await _cipher.decrypt(persisted) != clearText) {
      throw const MemoStorageException('本地加密备忘录写入校验失败');
    }
  }

  static const _migrationKey = 'memo_store.library_v2';
  bool get migrated => _preferences.getBool(_migrationKey) ?? false;
  bool get hasLegacyData =>
      _preferences.containsKey(_encryptedMemosKey) ||
      _preferences.containsKey(_legacyMemosKey) ||
      _preferences.containsKey(_pendingDeletedMemosKey);
  Future<void> markMigrated() async {
    if (!await _preferences.setBool(_migrationKey, true)) {
      throw const MemoStorageException('无法记录迁移状态');
    }
    await _preferences.reload();
    if (!migrated) throw const MemoStorageException('无法验证迁移状态');
  }
}
