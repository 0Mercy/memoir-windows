import 'dart:typed_data';
import 'memo_image.dart';
import 'dart:async';
import 'memo.dart';
import 'sync_meta.dart';

/// One locally encrypted unit. The owner binding survives disconnects so that
/// another account can never silently inherit existing notes or tombstones.
class MemoLibrary {
  MemoLibrary({
    Map<String, Memo>? records,
    this.owner,
    this.keyId,
    this.endpoint,
    this.syncKey,
    this.cursor = 0,
    this.lastSync,
    this.initialized = false,
    this.shareClipboard = false,
  }) : records = records ?? {};

  final Map<String, Memo> records;
  String? owner;
  String? keyId;
  String? endpoint;
  String? syncKey;
  int cursor;
  String? lastSync;
  bool initialized;
  bool shareClipboard;

  bool get connected => owner != null && endpoint != null && syncKey != null;
  int get pending => records.values.where((m) => m.syncMeta.pendingSync).length;
  Map<String, String> get folders => {
    for (final m in records.values)
      if (m.folderName != null) m.id: m.folderName!,
  };
  Map<String, Placement> get placements => {
    for (final p
        in records.values.map((m) => m.placement).whereType<Placement>())
      p.noteId: p,
  };
  List<Memo> get trash =>
      records.values.where((m) => m.trashContent != null).toList()
        ..sort((a, b) => b.expiresAt.compareTo(a.expiresAt));

  void purgeExpired(DateTime now, String device) {
    for (final memo in records.values.where((m) => m.expired(now)).toList()) {
      records[memo.id] = tombstone(memo.id, device, memo);
      removeUnused(memo.images.values.map((image) => image.id), device);
    }
  }

  Memo resolve(Memo note) => note.images.isEmpty
      ? note
      : note.copyWith(
          images: note.images.map(
            (marker, ref) => MapEntry(marker, records[ref.id]?.photo ?? ref),
          ),
        );

  void removeUnused(Iterable<String> candidates, String device) {
    final unused = candidates.toSet();
    if (unused.isEmpty) return;
    for (final note in records.values) {
      unused.removeAll(note.images.values.map((image) => image.id));
    }
    for (final id in unused) {
      final record = records[id];
      if (record == null || record.photo == null) continue;
      final deletion = tombstone(id, device, record);
      records[id] = owner == null
          ? deletion
          : record.copyWith(retiring: true, syncMeta: deletion.syncMeta);
    }
  }

  bool referencesImage(String id) => records.values.any(
    (note) => note.images.values.any((image) => image.id == id),
  );

  List<Memo> get visible =>
      records.values.where((m) => !m.deleted).map(resolve).toList()
        ..sort((a, b) {
          final order = b.updatedAt.compareTo(a.updatedAt);
          return order == 0 ? a.id.compareTo(b.id) : order;
        });

  MemoLibrary copy() => MemoLibrary(
    records: Map.of(records),
    owner: owner,
    keyId: keyId,
    endpoint: endpoint,
    syncKey: syncKey,
    cursor: cursor,
    lastSync: lastSync,
    initialized: initialized,
    shareClipboard: shareClipboard,
  );

  Map<String, Object?> toJson({bool external = false}) => {
    'format': 2,
    'owner': owner,
    'keyId': keyId,
    'endpoint': endpoint,
    'syncKey': syncKey,
    'cursor': cursor,
    'lastSync': lastSync,
    'initialized': initialized,
    if (shareClipboard) 'shareClipboard': true,
    'records': records.values
        .map((memo) => memo.toJson(external: external))
        .toList(),
  };

  factory MemoLibrary.fromJson(
    Map<String, dynamic> data, {
    Future<Uint8List> Function(String)? loadImage,
  }) {
    if (data['format'] != 2) throw const FormatException('不支持的本地存储版本');
    final library = MemoLibrary(
      owner: data['owner'] as String?,
      keyId: data['keyId'] as String?,
      endpoint: data['endpoint'] as String?,
      syncKey: data['syncKey'] as String?,
      cursor: data['cursor'] as int,
      lastSync: data['lastSync'] as String?,
      initialized: data['initialized'] as bool,
      shareClipboard: data['shareClipboard'] == true,
    );
    if (library.cursor < 0 ||
        (library.endpoint == null) != (library.syncKey == null) ||
        (library.owner == null &&
            (library.endpoint != null ||
                library.keyId != null ||
                library.cursor != 0))) {
      throw const FormatException('同步配置无效');
    }
    for (final value in data['records'] as List) {
      final row = value as Map<String, dynamic>;
      final id = row['id'] as String;
      final local = row['localImage'] == true;
      if (local && (loadImage == null || !MemoImage.validId.hasMatch(id))) {
        throw const FormatException('图片索引无效');
      }
      final memo = Memo.fromJson(
        row,
        localImage: local ? MemoImage.stored(id, () => loadImage!(id)) : null,
      );
      if (library.records.containsKey(memo.id)) {
        throw const FormatException('重复的备忘录');
      }
      library.records[memo.id] = row['retiring'] == true && memo.photo != null
          ? memo.copyWith(retiring: true)
          : memo;
    }
    return library;
  }
}

Memo tombstone(String id, String device, [Memo? previous]) => Memo(
  id: id,
  title: '',
  content: '',
  deleted: true,
  images: previous != null && !previous.deleted ? previous.images : const {},
  trashContent: previous != null && !previous.deleted ? previous.content : null,
  conflict: previous?.conflict ?? false,
  updatedAt: DateTime.now().toUtc().toIso8601String(),
  syncMeta: SyncMeta(
    deviceId: device,
    version: (previous?.syncMeta.version ?? 0) + 1,
    pendingSync: true,
    lastSyncedAt: previous?.syncMeta.lastSyncedAt,
    remoteVersion: previous?.syncMeta.remoteVersion ?? 0,
  ),
);

/// Only the connection and authenticated cursor survive across network waits.
class SyncLink {
  SyncLink(MemoLibrary state)
    : shareClipboard = state.shareClipboard,
      owner = state.owner!,
      endpoint = state.endpoint!,
      syncKey = state.syncKey!,
      keyId = state.keyId,
      cursor = state.cursor;

  final bool shareClipboard;
  final String owner;
  final String endpoint;
  final String syncKey;
  final String? keyId;
  final int cursor;
}

/// Every local read/modify/write is serialized. Network I/O must be performed
/// outside these synchronous callbacks so offline edits never wait on a server.
abstract class MemoRepository {
  Future<void> _tail = Future.value();

  Future<T> access<T>(T Function(MemoLibrary) action, {required bool write});

  Future<T> _run<T>(T Function(MemoLibrary) action, bool write) {
    final next = _tail.then((_) => access(action, write: write));
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace stack) {});
    return next;
  }

  Future<MemoLibrary> read() => _run((state) => state.copy(), false);
  Future<SyncLink?> readSyncLink() =>
      _run((state) => state.connected ? SyncLink(state) : null, false);

  Future<MemoLibrary> readCurrent(String device) async {
    final state = await read();
    final now = DateTime.now().toUtc();
    if (!state.records.values.any((m) => m.expired(now))) return state;
    return update((current) {
      current.purgeExpired(now, device);
      return current.copy();
    });
  }

  Future<T> update<T>(T Function(MemoLibrary) action) => _run(action, true);
  Future<List<Memo>> listMemos() => _run((state) => state.visible, false);
  Future<List<Memo>> searchMemos(String query) async {
    final keyword = query.trim().toLowerCase();
    return (await listMemos())
        .where(
          (m) =>
              m.title.toLowerCase().contains(keyword) ||
              m.displayContent.toLowerCase().contains(keyword),
        )
        .toList();
  }

  Future<Memo?> getMemoById(String id) => _run((state) {
    final memo = state.records[id];
    return memo == null || memo.deleted ? null : state.resolve(memo);
  }, false);
  Future<void> saveMemo(Memo memo) => update((state) {
    state.records[memo.id] = memo;
  });
  Future<void> deleteMemo(String id) => update((state) {
    final existing = state.records[id];
    if (existing != null && !existing.deleted) {
      state.records[id] = tombstone(id, existing.syncMeta.deviceId, existing);
    }
  });

  Future<List<String>> listPendingDeletedMemoIds() => _run(
    (state) => [
      for (final m in state.records.values)
        if (m.deleted &&
            m.photo == null &&
            !m.isOrganization &&
            m.syncMeta.pendingSync)
          m.id,
    ],
    false,
  );

  Future<void> enqueueDeletedMemo(String id) => update((state) {
    final existing = state.records[id];
    if (existing?.deleted != true) {
      state.records[id] = tombstone(
        id,
        existing?.syncMeta.deviceId ?? 'legacy',
        existing,
      );
    }
  });

  Future<void> markDeletedMemoSynced(String id) => update((state) {
    final m = state.records[id];
    if (m != null && m.deleted) {
      state.records[id] = m.copyWith(
        syncMeta: m.syncMeta.copyWith(pendingSync: false),
      );
    }
  });
}
