import 'dart:async';
import 'package:uuid/uuid.dart';
import '../../memos/domain/memo.dart';
import '../../memos/domain/memo_repository.dart';
import '../../memos/domain/sync_meta.dart';
import '../domain/sync_remote.dart';
import '../infrastructure/http_sync_remote.dart';
import '../infrastructure/device_pairing.dart';

class SyncReport {
  int uploaded = 0;
  int downloaded = 0;
  int conflicts = 0;
}

/// Single-flight, pull first, then compare-and-swap pending changes. The cursor
/// only advances when a complete authenticated page is committed locally.
class SyncEngine {
  SyncEngine(
    this._repository,
    this._deviceId, {
    this._factory = HttpSyncRemote.connect,
  });

  final MemoRepository _repository;
  final String _deviceId;
  final RemoteFactory _factory;
  Future<SyncReport>? _active;
  bool _configuring = false;
  String? _lastCheck;
  // A successful idle poll updates the UI without rewriting the library.
  String? get lastCheck => _lastCheck;
  static const _busy = SyncFailure('正在同步，请稍后再试');
  static const _wrongAccount = SyncFailure('此资料库已绑定其他账号，请使用原同步密钥');

  static const defaultServer = '';
  static String newRecoveryKey() => HttpSyncRemote.generateKey();
  static bool validCode(String code) => HttpSyncRemote.validInvitation(code);

  Future<String?> invitation({required bool issue}) async {
    final link = await _repository.readSyncLink();
    if (link == null || _configuring) return null;
    final remote = await HttpSyncRemote.connect(link.endpoint, link.syncKey);
    try {
      if (remote.keyId != link.keyId) throw _wrongAccount;
      return await remote.invitation(link.owner, issue: issue);
    } finally {
      remote.close();
    }
  }

  static bool validPairCode(String code) => DevicePairing.parse(code) != null;

  Future<String> issuePair() async {
    final link = await _repository.readSyncLink();
    if (link == null || _configuring) throw DevicePairing.failed;
    return DevicePairing.issue(link);
  }

  Future<void> join(String code) async {
    if ((await _repository.readSyncLink()) != null) throw _busy;
    final pair = await DevicePairing.redeem(code);
    await connect(pair.endpoint, pair.key, expectedOwner: pair.owner);
  }

  Future<SyncLink?> clipboardLink() async {
    final link = await _repository.readSyncLink();
    return link?.shareClipboard == true ? link : null;
  }

  Future<SyncLink?> setClipboard(bool value) => _repository.update((state) {
    if (!state.connected) return null;
    state.shareClipboard = value;
    return value ? SyncLink(state) : null;
  });

  Future<void> connect(
    String endpoint,
    String key, {
    String? expectedOwner,
    String? invitation,
  }) async {
    if (_configuring || _active != null) throw _busy;
    _configuring = true;
    SyncRemote? remote;
    try {
      remote = await _factory(endpoint, key.trim());
      final keyId = remote.keyId;
      final current = await _repository.read();
      if (invitation != null &&
          (current.owner != null ||
              current.keyId != null ||
              current.connected)) {
        throw _wrongAccount;
      }
      final previousKey = current.keyId;
      if (previousKey != null && previousKey != keyId) throw _wrongAccount;
      if (invitation != null) {
        if (remote is! HttpSyncRemote) throw _wrongAccount;
        expectedOwner = await remote.register(invitation);
      }
      final owner = await remote.authenticate();
      if (expectedOwner != null && owner != expectedOwner) throw _wrongAccount;
      if (owner.isEmpty) throw const SyncFailure('服务器未返回有效账号');
      final address = remote.endpoint;
      await _repository.update((state) {
        if ((state.owner != null && state.owner != owner) ||
            (state.keyId != null && state.keyId != keyId)) {
          throw _wrongAccount;
        }
        state.shareClipboard = false;
        state.owner = owner;
        state.keyId = keyId;
        state.endpoint = address;
        state.syncKey = key.trim();
      });
      _lastCheck = null;
    } finally {
      remote?.close();
      _configuring = false;
    }
  }

  Future<void> disconnect() async {
    if (_configuring || _active != null) throw _busy;
    _configuring = true;
    try {
      await _repository.update((state) {
        state.shareClipboard = false;
        state.endpoint = null;
        state.syncKey = null;
      });
      _lastCheck = null;
    } finally {
      _configuring = false;
    }
  }

  /// First event closes the gap between the last pull and subscribing.
  /// Termination tells the caller to resume polling, including on old servers.
  Stream<void> notifications() {
    final events = StreamController<void>();
    HttpSyncRemote? connection;
    bool cancelled = false;
    events.onCancel = () {
      cancelled = true;
      connection?.close();
    };
    events.onListen = () async {
      try {
        final link = await _repository.readSyncLink();
        if (cancelled || link == null) return;
        final remote = await HttpSyncRemote.connect(
          link.endpoint,
          link.syncKey,
        );
        connection = remote;
        if (cancelled || remote.keyId != link.keyId) return;
        final socket = await remote.subscribe().timeout(
          const Duration(seconds: 12),
        );
        if (cancelled) return;
        events.add(null);
        await for (final event in socket) {
          if (cancelled || event != 'changed') break;
          events.add(null);
        }
      } catch (_) {
        // Optional channel. Only authenticated HTTP pulls can change state.
      } finally {
        connection?.close();
        unawaited(events.close());
      }
    };
    return events.stream;
  }

  Future<SyncReport> synchronize() {
    if (_configuring) return Future.error(_busy);
    return _active ??= _run().whenComplete(() => _active = null);
  }

  Future<SyncReport> _run() async {
    final link = await _repository.readSyncLink();
    if (link == null) throw const SyncFailure('请先连接同步服务');
    final owner = link.owner;
    final remote = await _factory(link.endpoint, link.syncKey);
    final report = SyncReport();
    try {
      if (link.keyId != null && link.keyId != remote.keyId) throw _wrongAccount;
      if (await remote.authenticate() != owner) {
        throw const SyncFailure('同步账号已变化，已停止传输');
      }
      // An active peer can update a note between pull and push. Bound retries
      // so we never spin indefinitely or block further local editing.
      var cursor = link.cursor;
      for (var round = 0; round < 3; round++) {
        await _pull(remote, link, report, cursor);
        final current = await _repository.readCurrent(_deviceId);
        _checkLink(current, link);
        cursor = current.cursor;
        var retry = false;
        RecordFailure? skipped;
        final accepted = <Memo>[];
        try {
          final pending = current.records.values.where(
            (m) => m.syncMeta.pendingSync,
          );
          // Send bytes before references, and remove bytes last.
          for (final memo in [
            ...pending.where((m) => m.photo != null && !m.retiring),
            ...pending.where(
              (m) => m.photo == null && !m.id.startsWith('img_'),
            ),
            ...pending.where((m) => m.photo == null && m.id.startsWith('img_')),
            for (final m in pending.where((m) => m.retiring))
              if (!current.referencesImage(m.id))
                tombstone(m.id, _deviceId, m)
              else
                m.copyWith(retiring: false),
          ]) {
            if (memo.id.startsWith('img_') &&
                memo.photo == null &&
                (retry || skipped != null)) {
              continue;
            }
            try {
              if (!await remote.put(owner, memo)) {
                retry = true;
                continue;
              }
            } on RecordFailure catch (error) {
              skipped = error;
              continue;
            }
            accepted.add(memo);
            report.uploaded++;
          }
        } finally {
          if (accepted.isNotEmpty) {
            await _repository.update((state) {
              _checkLink(state, link);
              for (final sent in accepted) {
                final latest = state.records[sent.id];
                if (latest == null ||
                    latest.syncMeta.remoteVersion !=
                        sent.syncMeta.remoteVersion) {
                  continue;
                }
                var committed = latest;
                if (latest.retiring) {
                  if (state.referencesImage(sent.id)) {
                    committed = latest.copyWith(retiring: false);
                  } else if (sent.photo == null) {
                    committed = sent;
                  }
                }
                // Keep edits/deletes that happened while the HTTP request was in flight.
                state.records[sent.id] = committed.copyWith(
                  syncMeta: latest.syncMeta.copyWith(
                    remoteVersion: sent.syncMeta.remoteVersion + 1,
                    pendingSync:
                        committed.retiring || !committed.sameText(sent),
                    lastSyncedAt: DateTime.now().toUtc().toIso8601String(),
                  ),
                );
              }
            });
          }
        }
        if (!retry) {
          if (accepted.isNotEmpty) await _pull(remote, link, report, cursor);
          if (skipped != null) throw skipped;
          _lastCheck = DateTime.now().toUtc().toIso8601String();
          return report;
        }
      }
      throw const SyncFailure('其他设备正在编辑，修改已保留，将稍后重试');
    } finally {
      remote.close();
    }
  }

  void _checkLink(MemoLibrary state, SyncLink link) {
    if (state.owner != link.owner ||
        state.endpoint != link.endpoint ||
        state.syncKey != link.syncKey) {
      throw const SyncFailure('同步配置已变更，请重试');
    }
  }

  Future<void> _pull(
    SyncRemote remote,
    SyncLink link,
    SyncReport report,
    int after,
  ) async {
    for (var pageIndex = 0; pageIndex < 200; pageIndex++) {
      final page = await remote.changes(link.owner, after);
      if (page.records.isEmpty) return;
      if (page.cursor <= after) throw const SyncFailure('同步进度无效');
      await _repository.update((state) {
        _checkLink(state, link);
        if (state.cursor != after) throw _busy;
        for (final incoming in page.records) {
          final local = state.records[incoming.id];
          if (local != null) {
            if (incoming.syncMeta.remoteVersion <
                local.syncMeta.remoteVersion) {
              throw const SyncFailure('服务器版本回退，请检查备份');
            }
            if (incoming.syncMeta.remoteVersion ==
                local.syncMeta.remoteVersion) {
              continue;
            }
            // A conflict copy may still reference a removed image. Restore
            // its immutable payload under the newly observed revision.
            if (local.photo != null &&
                incoming.photo == null &&
                state.referencesImage(local.id)) {
              state.records[local.id] = local.copyWith(
                retiring: false,
                syncMeta: incoming.syncMeta.copyWith(
                  pendingSync: true,
                  deviceId: _deviceId,
                  version: incoming.syncMeta.version + 1,
                ),
              );
              report.downloaded++;
              continue;
            }
            if (local.syncMeta.pendingSync &&
                !local.sameText(incoming) &&
                !local.isOrganization &&
                !incoming.isOrganization &&
                !local.isWelcome) {
              // Concurrent edit vs. delete: retain the text. A stale local
              // deletion must never remove a newer remote edit.
              report.conflicts++;
              if (!local.deleted) {
                final copy = local.copyWith(
                  id: const Uuid().v4(),
                  conflict: true,
                  syncMeta: SyncMeta(
                    deviceId: _deviceId,
                    version: 1,
                    pendingSync: true,
                    lastSyncedAt: null,
                  ),
                );
                state.records[copy.id] = copy;
              }
            }
          }
          state.records[incoming.id] = incoming;
          report.downloaded++;
        }
        state.purgeExpired(DateTime.now().toUtc(), _deviceId);
        state.cursor = page.cursor;
        state.lastSync = DateTime.now().toUtc().toIso8601String();
      });
      after = page.cursor;
      if (!page.more) return;
    }
    throw const SyncFailure('本轮同步数据较多，下次将继续');
  }
}
