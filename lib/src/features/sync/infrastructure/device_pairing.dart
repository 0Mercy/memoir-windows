import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import '../../memos/domain/memo_repository.dart';
import '../domain/sync_remote.dart';
import 'http_sync_remote.dart';
import 'sync_envelope.dart';

/// The displayed secret never appears in a network request or server log.
/// Only a derived single-use lookup token and a sealed key leave the client.
class DevicePairing {
  static const failed = SyncFailure('配对失败，请检查服务版本、网络和配对码是否有效');
  static final _cipher = AesGcm.with256bits();
  static Future<({String id, SecretKey key})> _keys(String secret) async {
    final seed = SecretKey(base64Url.decode(base64Url.normalize(secret)));
    Future<List<int>> derive(String purpose) async =>
        (await Hmac.sha256().calculateMac(
          utf8.encode('memoir/pair/$purpose/v1'),
          secretKey: seed,
        )).bytes;
    return (
      id: base64UrlEncode(await derive('lookup')).replaceAll('=', ''),
      key: SecretKey(await derive('wrap')),
    );
  }

  static List<int> _aad(String origin, String owner) =>
      utf8.encode(jsonEncode(['memoir.pair.v1', origin, owner]));

  static Future<String> issue(SyncLink link) async {
    final remote = await HttpSyncRemote.connect(link.endpoint, link.syncKey);
    try {
      if (remote.keyId != link.keyId ||
          await remote.authenticate() != link.owner) {
        throw failed;
      }
      final random = Random.secure();
      final secret = base64UrlEncode(
        List.generate(18, (_) => random.nextInt(256)),
      );
      final keys = await _keys(secret);
      final expires = DateTime.now().millisecondsSinceEpoch + 300000;
      final box = await _cipher.encrypt(
        utf8.encode(jsonEncode([expires, link.syncKey])),
        secretKey: keys.key,
        aad: _aad(remote.endpoint, link.owner),
      );
      if (await remote.issuePair(keys.id, base64Encode(box.concatenation())) !=
          link.owner) {
        throw failed;
      }
      return '${remote.endpoint}#$secret';
    } catch (_) {
      throw failed;
    } finally {
      remote.close();
    }
  }

  static ({String origin, String secret})? parse(String code) {
    final parts = code.trim().split('#');
    if (parts.length != 2 ||
        !RegExp(r'^[A-Za-z0-9_-]{24}$').hasMatch(parts.last)) {
      return null;
    }
    try {
      return (origin: HttpSyncRemote.origin(parts.first), secret: parts.last);
    } catch (_) {
      return null;
    }
  }

  static Future<({String endpoint, String owner, String key})> redeem(
    String code,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..autoUncompress = false;
    try {
      final pair = parse(code) ?? (throw failed);
      final origin = pair.origin;
      if (origin.startsWith('http:')) client.findProxy = (_) => 'DIRECT';
      final keys = await _keys(pair.secret);
      Future<List<int>> claim() async {
        final req = await client.postUrl(Uri.parse('$origin/v1/pair'));
        req.followRedirects = false;
        req.headers.set(HttpHeaders.authorizationHeader, 'Pair ${keys.id}');
        req.contentLength = 0;
        final response = await req.close();
        if (response.statusCode != 200) throw failed;
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 1024) throw failed;
          bytes.addAll(chunk);
        }
        return bytes;
      }

      final data = jsonDecode(
        utf8.decode(await claim().timeout(const Duration(seconds: 12))),
      );
      final owner = data['owner'] as String;
      if (!SyncEnvelope.validId.hasMatch(owner)) throw failed;
      final clear = await _cipher.decrypt(
        SecretBox.fromConcatenation(
          base64Decode(data['box']),
          nonceLength: 12,
          macLength: 16,
        ),
        secretKey: keys.key,
        aad: _aad(origin, owner),
      );
      final values = jsonDecode(utf8.decode(clear)) as List;
      final remaining =
          (values.first as int) - DateTime.now().millisecondsSinceEpoch;
      if (remaining <= 0 || remaining > 330000) throw failed;
      return (endpoint: origin, owner: owner, key: values.last as String);
    } catch (_) {
      throw failed;
    } finally {
      client.close(force: true);
    }
  }
}
