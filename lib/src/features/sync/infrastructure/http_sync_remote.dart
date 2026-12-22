import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

import '../../memos/domain/memo.dart';
import '../domain/sync_remote.dart';
import 'sync_envelope.dart';

class HttpSyncRemote implements SyncRemote {
  HttpSyncRemote._(this.endpoint, this._envelope);
  static const _invalid = SyncFailure('同步服务响应不正确，请检查服务器版本和地址');
  final SyncEnvelope _envelope;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..autoUncompress = false;

  @override
  final String endpoint;
  @override
  String get keyId => _envelope.keyId;

  static String origin(String address) {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.port <= 0 ||
        uri.port > 65535 ||
        !(uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                (uri.host == '127.0.0.1' || uri.host == '::1')))) {
      throw const SyncFailure('请填写 HTTPS 服务器地址。本机测试可使用 http://127.0.0.1:8787');
    }
    return uri.origin;
  }

  static Future<HttpSyncRemote> connect(String address, String key) async {
    final uri = Uri.parse(origin(address));
    final api = HttpSyncRemote._(
      uri.origin,
      await SyncEnvelope.derive(key.trim()),
    );
    if (uri.scheme == 'http') api._client.findProxy = (_) => 'DIRECT';
    return api;
  }

  Socket? _transport;

  // Use an explicit upgrade so even same-host redirects cannot forward auth.
  Future<WebSocket> subscribe({bool clipboard = false}) async {
    final random = Random.secure();
    final nonce = base64Encode(List.generate(16, (_) => random.nextInt(256)));
    final accept = await Sha1().hash(
      ascii.encode('${nonce}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'),
    );
    final request = await _client.getUrl(
      Uri.parse(clipboard ? '$endpoint/v1/clipboard' : '$endpoint/v1/events'),
    );
    request.followRedirects = false;
    request.headers
      ..set('Authorization', 'Bearer ${_envelope.bearer}')
      ..set('Connection', 'Upgrade')
      ..set('Upgrade', 'websocket')
      ..set('Sec-WebSocket-Key', nonce)
      ..set('Sec-WebSocket-Version', '13');
    final response = await request.close();
    if (response.statusCode != 101 ||
        response.headers.value('upgrade')?.toLowerCase() != 'websocket' ||
        response.headers.value('connection')?.toLowerCase() != 'upgrade' ||
        response.headers.value('sec-websocket-accept') !=
            base64Encode(accept.bytes) ||
        response.headers['sec-websocket-extensions'] != null ||
        response.headers['sec-websocket-protocol'] != null) {
      throw _invalid;
    }
    final socket = await response.detachSocket();
    if (_closed) {
      socket.destroy();
      throw _invalid;
    }
    _transport = socket;
    return WebSocket.fromUpgradedSocket(
      socket,
      serverSide: false,
      compression: CompressionOptions.compressionOff,
    )..pingInterval = const Duration(seconds: 30);
  }

  Future<String> issuePair(String id, String box) async =>
      (await _request('pair', write: {'id': id, 'box': box}))['owner']
          as String;

  static String generateKey() {
    final random = Random.secure();
    return 'm1.${base64UrlEncode(List.generate(32, (_) => random.nextInt(256))).replaceAll("=", "")}';
  }

  Future<String> register(String code) async {
    final data = await _request('register', invitation: code);
    final owner = data['owner'];
    if (owner is! String || !SyncEnvelope.validId.hasMatch(owner)) {
      throw _invalid;
    }
    return owner;
  }

  Future<String?> invitation(String owner, {required bool issue}) async {
    final data = await _request('invites', write: issue ? {} : null);
    if (data['owner'] != owner) throw _invalid;
    if (!issue) return data['allowed'] == true ? '' : null;
    final code = data['code'];
    if (code is! String || !validInvitation(code)) throw _invalid;
    return code;
  }

  static bool validInvitation(String code) =>
      RegExp(r'^MEMO-[A-F0-9]{8}(-[A-F0-9]{8}){3}$').hasMatch(code);

  Future<Map<String, dynamic>> _request(
    String route, {
    Map<String, Object>? write,
    String? invitation,
  }) async {
    Future<Map<String, dynamic>> send() async {
      final request = await _client.openUrl(
        invitation != null
            ? 'POST'
            : write == null
            ? 'GET'
            : 'PUT',
        Uri.parse('$endpoint/v1/$route'),
      );
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_envelope.bearer}',
      );
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (invitation != null) {
        if (!validInvitation(invitation)) throw const SyncFailure('邀请码格式不正确');
        request.headers.set('X-Memoir-Invite', invitation);
        request.contentLength = 0;
      }
      if (write != null && route != 'invites') {
        request.headers.contentType = ContentType.json;
        final body = utf8.encode(jsonEncode(write));
        if (route == 'pair') request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      if (response.statusCode == 401 || response.statusCode == 403) {
        if (invitation != null) {
          throw const SyncFailure('邀请码无效、已使用或已过期。若上次注册中断，请用已保存的恢复密钥连接。');
        }
        throw const SyncFailure('密钥无效或账号已停用，请检查同步设置');
      }
      if (response.statusCode == 413) throw const SyncFailure('备忘录过大，已保留在本机');
      if (response.statusCode >= 500) {
        throw const SyncFailure('同步服务暂时不可用，将自动重试');
      }
      if (response.statusCode != 200 && response.statusCode != 409) {
        throw _invalid;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in response) {
        if (bytes.length + part.length > 3000000) throw _invalid;
        bytes.add(part);
      }
      final json =
          jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String, dynamic>;
      if (response.statusCode == 409) {
        if (write != null && json['error'] == 'stale_revision') {
          return {'stale': true};
        }
        throw const SyncFailure('服务器记录早于本机同步进度，请核对服务器备份');
      }
      return json;
    }

    try {
      return await send().timeout(const Duration(seconds: 20));
    } on SyncFailure {
      rethrow;
    } on HandshakeException {
      throw const SyncFailure('无法验证 HTTPS 证书，请检查服务器地址和证书');
    } on IOException {
      throw const SyncFailure('暂时无法连接，修改已保存在本机');
    } on TimeoutException {
      throw const SyncFailure('同步超时，修改已保存在本机');
    } catch (_) {
      throw _invalid;
    }
  }

  @override
  Future<String> authenticate() async {
    final data = await _request('account');
    final owner = data['owner'];
    if (data['protocol'] != 1 ||
        owner is! String ||
        !SyncEnvelope.validId.hasMatch(owner)) {
      throw _invalid;
    }
    return owner;
  }

  @override
  Future<ChangePage> changes(String owner, int after) async {
    final data = await _request('changes?after=$after');
    if (data['owner'] != owner ||
        data['more'] is! bool ||
        data['items'] is! List) {
      throw _invalid;
    }
    final items = data['items'] as List;
    if (items.length > 50 || (items.isEmpty && data['more'] == true)) {
      throw _invalid;
    }
    final records = <Memo>[];
    var cursor = after;
    for (final row in items) {
      if (row is! Map ||
          row['seq'] is! int ||
          row['id'] is! String ||
          row['revision'] is! int ||
          row['box'] is! String ||
          (row['seq'] as int) <= cursor) {
        throw _invalid;
      }
      cursor = row['seq'] as int;
      records.add(
        await _envelope.open(
          owner,
          row['id'] as String,
          row['revision'] as int,
          row['box'] as String,
        ),
      );
    }
    return (records: records, cursor: cursor, more: data['more'] as bool);
  }

  @override
  Future<bool> put(String owner, Memo memo) async {
    final box = await _envelope.seal(owner, memo);
    final base = memo.syncMeta.remoteVersion;
    final data = await _request(
      'memos/${memo.id}',
      write: {'base': base, 'box': box},
    );
    if (data['stale'] == true) return false;
    if (data['owner'] != owner ||
        data['id'] != memo.id ||
        data['revision'] != base + 1) {
      throw _invalid;
    }
    return true;
  }

  bool _closed = false;

  @override
  void close() {
    _closed = true;
    _transport?.destroy();
    _client.close(force: true);
  }
}
