import '../../memos/domain/memo.dart';

/// Safe-to-display errors only. Do not surface raw response bodies or URLs.
class SyncFailure implements Exception {
  const SyncFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Only this record is unsuitable for transfer. Keep syncing other records.
class RecordFailure extends SyncFailure {
  const RecordFailure(super.message);
}

typedef ChangePage = ({List<Memo> records, int cursor, bool more});
typedef RemoteFactory =
    Future<SyncRemote> Function(String endpoint, String key);

abstract interface class SyncRemote {
  String get endpoint;
  String get keyId;
  Future<String> authenticate();
  Future<ChangePage> changes(String owner, int after);

  /// False means the base revision is stale. Pull before retrying.
  Future<bool> put(String owner, Memo memo);
  void close();
}
