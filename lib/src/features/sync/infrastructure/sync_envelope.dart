import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import '../../memos/domain/memo.dart';
import '../../memos/domain/sync_meta.dart';
import '../domain/sync_remote.dart';

class SyncEnvelope {
  SyncEnvelope._(this.bearer, this._key, this.keyId);
  final String bearer;
  // Local binding only. This value cannot authenticate HTTP requests.
  final String keyId;
  final SecretKey _key;
  final _aes = AesGcm.with256bits();
  static final validId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  static Future<SyncEnvelope> derive(String key) async {
    if (!RegExp(r'^m1\.[a-zA-Z0-9_-]{43}$').hasMatch(key)) {
      throw const SyncFailure('请粘贴完整的同步密钥，以 m1. 开头');
    }
    final bytes = base64Url.decode(base64Url.normalize(key.substring(3)));
    if ('m1.${base64UrlEncode(bytes).replaceAll('=', '')}' != key) {
      throw const SyncFailure('同步密钥格式不正确');
    }
    final root = SecretKey(bytes);
    Future<List<int>> derive(String purpose) async =>
        (await Hmac.sha256().calculateMac(
          utf8.encode('memoir/$purpose/v1'),
          secretKey: root,
        )).bytes;
    return SyncEnvelope._(
      base64UrlEncode(await derive('auth')).replaceAll('=', ''),
      SecretKey(await derive('content')),
      base64UrlEncode(await derive('binding')),
    );
  }

  List<int> _aad(String owner, String id, int revision) =>
      utf8.encode(jsonEncode(['memoir.sync.v1', owner, id, revision]));

  Future<String> seal(String owner, Memo memo) async {
    if (!validId.hasMatch(memo.id)) {
      throw const RecordFailure('备忘录编号不兼容，内容仍保存在本机');
    }
    final clear = utf8.encode(
      jsonEncode({
        'content': memo.content,
        'deleted': memo.deleted,
        ...memo.organizationJson,
        ...memo.imageRefs,
        if (memo.photo case final image?)
          'photo': base64Encode(await image.read()),
        if (memo.trashContent != null) 'trash': memo.trashContent,
        'conflict': memo.conflict,
        'updatedAt': memo.updatedAt,
        'version': memo.syncMeta.version,
        'deviceId': memo.syncMeta.deviceId,
      }),
    );
    if (clear.length > 1048576) {
      throw const RecordFailure('部分备忘录超过 1 MB，已保留在本机，请拆分后再同步');
    }
    final box = await _aes.encrypt(
      clear,
      secretKey: _key,
      aad: _aad(owner, memo.id, memo.syncMeta.remoteVersion + 1),
    );
    return base64Encode(box.concatenation());
  }

  Future<Memo> open(String owner, String id, int revision, String data) async {
    try {
      if (!validId.hasMatch(id) || revision < 1 || data.length > 1400000) {
        throw const FormatException();
      }
      final box = SecretBox.fromConcatenation(
        base64Decode(data),
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _aes.decrypt(
        box,
        secretKey: _key,
        aad: _aad(owner, id, revision),
      );
      final fields = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
      final content = fields['content'] as String;
      final deleted = fields['deleted'] as bool;
      final trash = fields['trash'] as String?;
      if (!deleted && trash != null) throw const FormatException();
      final version = fields['version'] as int;
      final device = fields['deviceId'] as String;
      final date = DateTime.parse(fields['updatedAt'] as String);
      if (version < 1 || device.isEmpty || (deleted && content.isNotEmpty)) {
        throw const FormatException();
      }
      return Memo.fromJson({
        ...fields,
        'id': id,
        'updatedAt': date.toUtc().toIso8601String(),
        'conflict': fields['conflict'] as bool,
        'syncMeta': SyncMeta(
          deviceId: device,
          version: version,
          pendingSync: false,
          remoteVersion: revision,
          lastSyncedAt: DateTime.now().toUtc().toIso8601String(),
        ).toJson(),
      });
    } catch (_) {
      throw const SyncFailure('远端数据未通过完整性校验，本机内容已保留');
    }
  }
}
