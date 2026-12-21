import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import '../../memos/domain/memo_repository.dart';

/// Binary envelope. A short per-connection replay window holds nonces only.
class ClipboardCipher {
  ClipboardCipher._(this._key, this._aad);
  final SecretKey _key;
  final List<int> _aad;
  final _aes = AesGcm.with256bits();
  final _recent = <String>{};
  int _latest = 0;
  static const limit = 65536;
  static Future<ClipboardCipher> forLink(SyncLink link) async {
    final root = SecretKey(
      base64Url.decode(base64Url.normalize(link.syncKey.substring(3))),
    );
    final material = await Hmac.sha256().calculateMac(
      utf8.encode('memoir/clipboard/v1'),
      secretKey: root,
    );
    return ClipboardCipher._(
      SecretKey(material.bytes),
      utf8.encode(jsonEncode(['memoir.clipboard.v1', link.owner])),
    );
  }

  Future<List<int>?> seal(String text) async {
    if (text.isEmpty || text.length > limit || text.contains('\u0000')) {
      return null;
    }
    final bytes = utf8.encode(text);
    if (bytes.length > limit) return null;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    _latest = stamp;
    final box = await _aes.encrypt(
      [...ascii.encode('$stamp:'), ...bytes],
      secretKey: _key,
      aad: _aad,
    );
    _remember(box);
    return box.concatenation();
  }

  void _remember(SecretBox box) {
    _recent.add(base64Encode(box.nonce));
    if (_recent.length > 512) _recent.remove(_recent.first);
  }

  Future<String?> open(List<int> packet) async {
    if (packet.length < 30 || packet.length > 66000) return null;
    final box = SecretBox.fromConcatenation(
      packet,
      nonceLength: 12,
      macLength: 16,
    );
    if (_recent.contains(base64Encode(box.nonce))) return null;
    final bytes = await _aes.decrypt(box, secretKey: _key, aad: _aad);
    final split = bytes.indexOf(58);
    if (split < 1 || split > 18 || bytes.length - split - 1 > limit) {
      return null;
    }
    final stamp = int.parse(ascii.decode(bytes.sublist(0, split)));
    final age = DateTime.now().microsecondsSinceEpoch - stamp;
    if (age.abs() > 30000000 || stamp <= _latest) return null;
    final value = utf8.decode(bytes.sublist(split + 1));
    if (value.isEmpty || value.contains('\u0000')) return null;
    _latest = stamp;
    _remember(box);
    return value;
  }
}
