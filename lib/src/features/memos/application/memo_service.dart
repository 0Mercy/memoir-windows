import '../domain/memo_image.dart';
import 'package:secure_memo_app/src/core/utils/memo_title.dart';
import 'package:secure_memo_app/src/features/memos/domain/memo.dart';
import 'package:secure_memo_app/src/features/memos/domain/memo_repository.dart';
import 'package:secure_memo_app/src/features/memos/domain/memo_sync_adapter.dart';
import 'package:secure_memo_app/src/features/memos/domain/sync_meta.dart';
import 'package:uuid/uuid.dart';

import '../../sync/application/sync_engine.dart';

typedef LibraryView = ({
  List<Memo> memos,
  List<Memo> trash,
  Map<String, String> folders,
  Map<String, Placement> placements,
  int pending,
  String? endpoint,
  String? lastSync,
  bool bound,
  bool shareClipboard,
  String? accountLabel,
});

class MemoService {
  MemoService({
    required this._repository,
    required this._deviceId,
    this._syncAdapter,
  });

  final MemoRepository _repository;
  final String _deviceId;
  MemoSyncAdapter? _syncAdapter;
  late final SyncEngine sync = SyncEngine(_repository, _deviceId);

  Future<LibraryView> snapshot() async {
    final state = await _repository.readCurrent(_deviceId);
    return (
      memos: state.visible,
      trash: state.trash,
      folders: state.folders,
      placements: state.placements,
      pending: state.pending,
      endpoint: state.endpoint,
      lastSync: sync.lastCheck ?? state.lastSync,
      bound: state.owner != null,
      shareClipboard: state.shareClipboard,
      // Display only. Authorization always uses the full authenticated identity.
      accountLabel: state.owner?.split('-').first,
    );
  }

  Future<bool> initialize() async {
    if ((await _repository.read()).initialized) return false;
    return _repository.update((state) {
      if (state.initialized) return false;
      state.initialized = true;
      if (state.records.isNotEmpty) return false;
      state.records['seed-memo'] = Memo(
        id: 'seed-memo',
        title: deriveMemoTitle(Memo.welcomeContent),
        content: Memo.welcomeContent,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
        syncMeta: SyncMeta(
          deviceId: _deviceId,
          version: 1,
          pendingSync: true,
          lastSyncedAt: null,
        ),
      );
      return true;
    });
  }

  void configureSyncAdapter(MemoSyncAdapter? syncAdapter) {
    _syncAdapter = syncAdapter;
  }

  Future<List<Memo>> listMemos() {
    return _repository.listMemos();
  }

  Future<List<Memo>> searchMemos(String query) {
    if (query.trim().isEmpty) {
      return _repository.listMemos();
    }
    return _repository.searchMemos(query);
  }

  void _metadata(
    MemoLibrary state,
    String id, {
    String? name,
    Placement? placement,
  }) {
    final old = state.records[id];
    if (old != null && !old.isOrganization) throw StateError('分类记录冲突');
    state.records[id] = Memo(
      id: id,
      title: '',
      content: '',
      deleted: true,
      folderName: name,
      placement: placement,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
      syncMeta: SyncMeta(
        deviceId: _deviceId,
        version: (old?.syncMeta.version ?? 0) + 1,
        pendingSync: true,
        lastSyncedAt: old?.syncMeta.lastSyncedAt,
        remoteVersion: old?.syncMeta.remoteVersion ?? 0,
      ),
    );
  }

  Future<void> editFolder(String? id, String? name) =>
      _repository.update((state) {
        if (id != null && state.records[id]?.folderName == null) {
          throw StateError('文件夹已移除');
        }
        if (name == null) {
          if (id == null) throw StateError('未选择文件夹');
          // Removing the folder leaves every note intact. Unresolved references
          // are displayed under Unfiled, even for a device that was offline.
          _metadata(state, id);
          return;
        }
        final value = name.trim();
        if (value.isEmpty ||
            value.runes.length > 60 ||
            state.folders.entries.any(
              (entry) =>
                  entry.key != id &&
                  entry.value.toLowerCase() == value.toLowerCase(),
            )) {
          throw ArgumentError('文件夹名称无效或已存在');
        }
        _metadata(state, id ?? const Uuid().v4(), name: value);
      });

  void _file(MemoLibrary state, String id, {String? folderId, bool? pinned}) {
    final note = state.records[id];
    if (note == null || note.deleted) throw StateError('记录已删除');
    if (folderId != null &&
        folderId.isNotEmpty &&
        state.records[folderId]?.folderName == null) {
      throw StateError('文件夹已移除');
    }
    final key = placementId(id);
    final previous = state.records[key]?.placement;
    final next = (
      noteId: id,
      folderId: folderId ?? previous?.folderId ?? '',
      pinned: pinned ?? previous?.pinned ?? false,
    );
    if (previous != next) _metadata(state, key, placement: next);
  }

  Future<void> organize(String id, {String? folderId, bool? pinned}) =>
      _repository.update(
        (state) => _file(state, id, folderId: folderId, pinned: pinned),
      );

  Future<Memo> saveMemo({
    String? id,
    required String content,
    int version = 1,
    Memo? editing,
    String? initialFolder,
    Map<String, MemoImage>? images,
  }) async {
    final memo = await _repository.update((state) {
      final previous = state.records[editing?.id ?? id];
      // A note may have changed remotely while the editor was open. Preserve
      // both versions rather than applying the stale editor to the new text.
      final stale =
          editing != null && (previous == null || !previous.sameText(editing));
      final base = stale ? null : previous;
      final refs =
          images ??
          editing?.images ??
          base?.images ??
          const <String, MemoImage>{};
      final markers = MemoImage.marker
          .allMatches(content)
          .map((m) => m[0]!)
          .toSet();
      final used = {
        for (final e in refs.entries)
          if (markers.contains(e.key)) e.key: e.value,
      };
      for (final image in used.values) {
        final old = state.records[image.id];
        if (old != null && old.photo != null) {
          if (old.retiring) {
            state.records[image.id] = old.copyWith(retiring: false);
          }
          continue;
        }
        if (!image.available) continue;
        if (old != null && !old.deleted) throw StateError('图片编号冲突');
        state.records[image.id] = Memo(
          id: image.id,
          title: '',
          content: '',
          deleted: true,
          updatedAt: DateTime.now().toUtc().toIso8601String(),
          photo: image,
          syncMeta: SyncMeta(
            deviceId: _deviceId,
            version: (old?.syncMeta.version ?? 0) + 1,
            pendingSync: true,
            lastSyncedAt: null,
            remoteVersion: old?.syncMeta.remoteVersion ?? 0,
          ),
        );
      }
      final saved = Memo(
        id: stale
            ? const Uuid().v4()
            : (editing?.id ?? id ?? const Uuid().v4()),
        title: deriveMemoTitle(readableText(content, used)),
        images: used,
        content: content,
        conflict: stale,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
        syncMeta: SyncMeta(
          deviceId: _deviceId,
          version: base == null ? version : base.syncMeta.version + 1,
          pendingSync: true,
          lastSyncedAt: base?.syncMeta.lastSyncedAt,
          remoteVersion: base?.syncMeta.remoteVersion ?? 0,
        ),
      );
      state.records[saved.id] = saved;
      if (base != null) {
        state.removeUnused(
          base.images.values.map((image) => image.id),
          _deviceId,
        );
      }
      if (previous == null &&
          initialFolder != null &&
          state.records[initialFolder]?.folderName != null) {
        _file(state, saved.id, folderId: initialFolder);
      }
      return saved;
    });
    // The legacy CloudBase adapter is not assembled in the production app.
    final adapter = _syncAdapter;
    if (adapter != null) {
      try {
        await adapter.pushMemo(memo);
        await _acknowledge(memo);
      } catch (_) {
        // The pending flag was persisted before attempting the upload.
      }
    }
    return memo;
  }

  Future<void> _acknowledge(Memo memo) => _repository.update((state) {
    final current = state.records[memo.id];
    if (current != null &&
        current.sameText(memo) &&
        current.updatedAt == memo.updatedAt) {
      state.records[memo.id] = memo.copyWith(
        syncMeta: memo.syncMeta.copyWith(
          pendingSync: false,
          lastSyncedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
    }
  });

  Future<int> syncPendingMemos() async {
    final MemoSyncAdapter? syncAdapter = _syncAdapter;
    if (syncAdapter == null) {
      return 0;
    }

    final List<Memo> memos = await _repository.listMemos();
    int syncedCount = 0;

    for (final Memo memo in memos.where(
      (Memo item) => item.syncMeta.pendingSync,
    )) {
      try {
        await syncAdapter.pushMemo(memo);
        await _acknowledge(memo);
        syncedCount += 1;
      } catch (_) {
        // Keep pending state for the next retry.
      }
    }

    final List<String> deletedIds = await _repository
        .listPendingDeletedMemoIds();
    for (final String id in deletedIds) {
      try {
        await syncAdapter.deleteMemo(id);
        await _repository.markDeletedMemoSynced(id);
      } catch (_) {
        // Keep delete queued for the next retry.
      }
    }

    return syncedCount;
  }

  Future<void> moveMany(List<Memo> notes, String folder) =>
      _repository.update((state) {
        for (final note in notes) {
          _file(state, note.id, folderId: folder);
        }
      });

  Future<void> changeTrashed(Memo selected, {required bool restore}) =>
      changeTrashedMany([selected], restore: restore);

  Future<void> changeTrashedMany(List<Memo> items, {required bool restore}) =>
      _repository.update((state) {
        final now = DateTime.now().toUtc();
        for (final selected in items) {
          final current = state.records[selected.id];
          if (current == null ||
              current.trashContent == null ||
              !current.sameText(selected) ||
              current.expired(now)) {
            throw StateError('记录已变化或已过期');
          }
          final next = tombstone(current.id, _deviceId, current);
          state.records[current.id] = restore
              ? next.copyWith(
                  deleted: false,
                  content: current.trashContent,
                  images: current.images,
                )
              : next;
          if (!restore) {
            state.removeUnused(
              current.images.values.map((image) => image.id),
              _deviceId,
            );
          }
        }
      });

  Future<void> deleteMemo(String id, {Memo? editing}) async {
    await _delete({id: editing});
  }

  Future<List<Memo>> deleteMany(List<Memo> notes) =>
      _delete({for (final note in notes) note.id: note});

  // Return the exact tombstones for undo, never a later snapshot from sync.
  Future<List<Memo>> _delete(Map<String, Memo?> requested) async {
    final deleted = await _repository.update((state) {
      final items = <Memo>[];
      for (final entry in requested.entries) {
        final latest = state.records[entry.key];
        final editing = entry.value;
        if (editing != null &&
            (latest == null || latest.deleted || !latest.sameText(editing))) {
          throw StateError('备忘录已在其他设备更新，请重新打开后再删除');
        }
        if (latest?.deleted == true) continue;
        final item = tombstone(entry.key, _deviceId, latest);
        state.records[item.id] = item;
        items.add(item);
      }
      return items;
    });
    final syncAdapter = _syncAdapter;
    if (syncAdapter != null) {
      for (final item in deleted) {
        try {
          await syncAdapter.deleteMemo(item.id);
          await _repository.markDeletedMemoSynced(item.id);
        } catch (_) {
          // Keep delete queued for later retry.
        }
      }
    }
    return deleted;
  }
}
