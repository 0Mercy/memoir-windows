import 'package:cloudbase_flutter/cloudbase_flutter.dart';
import 'package:secure_memo_app/src/app/app_config.dart';
import 'package:secure_memo_app/src/features/memos/domain/memo.dart';
import 'package:secure_memo_app/src/features/memos/domain/memo_sync_adapter.dart';

class CloudSyncException implements Exception {
  const CloudSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class CloudIdentityProvider {
  Future<String?> currentUserId();
}

class CloudBaseIdentityProvider implements CloudIdentityProvider {
  CloudBaseIdentityProvider(this._app);

  final CloudBase _app;

  @override
  Future<String?> currentUserId() async {
    final SignInRes result = await _app.auth.getSession();
    return result.data?.session?.user?.id;
  }
}

abstract interface class CloudMemoBackend {
  Future<void> upsertMemo({required String ownerId, required Memo memo});

  Future<void> deleteMemo({required String ownerId, required String memoId});
}

class CloudBaseMysqlMemoBackend implements CloudMemoBackend {
  CloudBaseMysqlMemoBackend(this._app);

  final CloudBase _app;

  @override
  Future<void> upsertMemo({required String ownerId, required Memo memo}) async {
    final MySqlWriteResponse response = await _app.mysql.insert(
      table: 'memos',
      data: <String, dynamic>{
        'owner_id': ownerId,
        'memo_id': memo.id,
        'title': memo.title,
        'content': memo.content,
        'updated_at': memo.updatedAt,
        'device_id': memo.syncMeta.deviceId,
        'version': memo.syncMeta.version,
      },
      upsert: true,
      onConflict: 'owner_id,memo_id',
    );
    if (!response.isSuccess) {
      throw CloudSyncException(
        response.message ?? response.code ?? 'CloudBase 写入失败',
      );
    }
  }

  @override
  Future<void> deleteMemo({
    required String ownerId,
    required String memoId,
  }) async {
    final MySqlWriteResponse response = await _app.mysql.delete(
      table: 'memos',
      filters: <String, String>{
        'owner_id': 'eq.$ownerId',
        'memo_id': 'eq.$memoId',
      },
    );
    if (!response.isSuccess) {
      throw CloudSyncException(
        response.message ?? response.code ?? 'CloudBase 删除失败',
      );
    }
  }
}

class CloudBaseSyncService implements MemoSyncAdapter {
  CloudBaseSyncService._({
    required CloudBase this._app,
    required this._identityProvider,
    required this._backend,
  });

  CloudBaseSyncService.forTesting({
    required this._identityProvider,
    required this._backend,
  }) : _app = null;

  final CloudBase? _app;
  final CloudIdentityProvider _identityProvider;
  final CloudMemoBackend _backend;

  CloudBase get app => _app!;

  static Future<CloudBaseSyncService?> create(AppConfig config) async {
    if (!config.isConfigured) {
      return null;
    }

    final CloudBase app = await CloudBase.init(
      env: config.cloudBaseEnv,
      region: config.cloudBaseRegion,
    );
    return CloudBaseSyncService._(
      app: app,
      identityProvider: CloudBaseIdentityProvider(app),
      backend: CloudBaseMysqlMemoBackend(app),
    );
  }

  @override
  Future<void> pushMemo(Memo memo) async {
    final String ownerId = await _requireOwnerId();
    await _backend.upsertMemo(ownerId: ownerId, memo: memo);
  }

  @override
  Future<void> deleteMemo(String id) async {
    final String ownerId = await _requireOwnerId();
    await _backend.deleteMemo(ownerId: ownerId, memoId: id);
  }

  Future<String> _requireOwnerId() async {
    final String? ownerId = await _identityProvider.currentUserId();
    if (ownerId == null || ownerId.isEmpty) {
      throw const CloudSyncException('未登录时禁止上传或删除云端备忘录');
    }
    return ownerId;
  }
}
