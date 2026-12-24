import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../clipboard/domain/clip.dart';
import '../../memos/domain/memo_repository.dart';

/// Text retains the deployed wire format. The leading colon in authenticated
/// image fragments makes v1 readers ignore them before attempting UTF-8.
class ClipboardCipher {
  ClipboardCipher._(this._key, this._aad);
  final SecretKey _key;
  final List<int> _aad;
  final _aes = AesGcm.with256bits();
  final _recent = <String>{};
  int _latest = 0;
  static const limit = Clip.textLimit;
  static const _fragment = 60 * 1024;
  static const _header = 36;
  static const _imageMagic = 0x3a494d31; // :IM1
  _IncomingImage? _partial;
  Timer? _expiry;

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

  void discardPartial() {
    _expiry?.cancel();
    _expiry = null;
    _partial = null;
  }

  int localChange() {
    discardPartial();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    _latest = max(stamp, _latest);
    return stamp;
  }

  Future<Uint8List> _encrypt(List<int> bytes) async {
    final box = await _aes.encrypt(bytes, secretKey: _key, aad: _aad);
    _remember(box);
    return box.concatenation();
  }

  Future<Uint8List?> seal(String text) async {
    final clip = Clip.parse(text);
    if (clip == null) return null;
    final stamp = localChange();
    return _encrypt(
      (BytesBuilder(copy: false)
            ..add(ascii.encode('$stamp:'))
            ..add(clip.bytes))
          .takeBytes(),
    );
  }

  Stream<Uint8List> sealImage(Uint8List bytes) async* {
    if (Clip.parse(bytes) == null) return;
    final stamp = localChange();
    final random = Random.secure();
    final id = Uint8List.fromList(
      List.generate(16, (_) => random.nextInt(256)),
    );
    for (int offset = 0; offset < bytes.length; offset += _fragment) {
      final end = min(bytes.length, offset + _fragment);
      final part = Uint8List(_header + end - offset);
      ByteData.sublistView(part)
        ..setUint32(0, _imageMagic)
        ..setInt64(4, stamp)
        ..setUint32(28, bytes.length)
        ..setUint32(32, offset);
      part.setRange(12, 28, id);
      part.setRange(_header, part.length, bytes, offset);
      yield await _encrypt(part);
    }
  }

  void _remember(SecretBox box) {
    _recent.add(base64Encode(box.nonce));
    if (_recent.length > 512) _recent.remove(_recent.first);
  }

  Future<String?> open(List<int> packet) async {
    final data = (await openClip(packet))?.data;
    return data is String ? data : null;
  }

  bool _fresh(int stamp) {
    final age = DateTime.now().microsecondsSinceEpoch - stamp;
    return age.abs() <= 30000000 && stamp > _latest;
  }

  Future<Clip?> openClip(List<int> packet) async {
    if (packet.length < 30 || packet.length > 66000) return null;
    final box = SecretBox.fromConcatenation(
      packet,
      nonceLength: 12,
      macLength: 16,
    );
    if (_recent.contains(base64Encode(box.nonce))) return null;
    final clear = await _aes.decrypt(box, secretKey: _key, aad: _aad);
    _remember(box);
    if (clear.first == 58) {
      return _acceptFragment(
        clear is Uint8List ? clear : Uint8List.fromList(clear),
      );
    }
    final split = clear.indexOf(58);
    if (split < 1 || split > 18 || clear.length - split - 1 > limit) {
      return null;
    }
    final stamp = int.tryParse(ascii.decode(clear.sublist(0, split)));
    if (stamp == null || !_fresh(stamp) || stamp <= (_partial?.stamp ?? 0)) {
      return null;
    }
    final clip = Clip.parse(utf8.decode(clear.sublist(split + 1)));
    if (clip == null) return null;
    discardPartial();
    _latest = stamp;
    return clip;
  }

  // One in-flight image per connection. The relay may discard busy frames.
  // Missing, mixed, superseded and expired transfers must never be pasted.
  Clip? _acceptFragment(Uint8List part) {
    if (part.length <= _header) return null;
    final header = ByteData.sublistView(part);
    if (header.getUint32(0) != _imageMagic) return null;
    final stamp = header.getInt64(4);
    final id = base64Encode(Uint8List.sublistView(part, 12, 28));
    final total = header.getUint32(28);
    final offset = header.getUint32(32);
    if (!_fresh(stamp) ||
        total > Clip.imageLimit ||
        offset >= total ||
        part.length - _header != min(_fragment, total - offset)) {
      return null;
    }
    if (offset == 0) {
      if (stamp <= (_partial?.stamp ?? 0)) return null;
      discardPartial();
      _partial = _IncomingImage(stamp, id, total);
      _expiry = Timer(const Duration(seconds: 30), discardPartial);
    }
    final image = _partial;
    if (image == null ||
        image.stamp != stamp ||
        image.id != id ||
        image.bytes.length != total ||
        image.offset != offset) {
      return null;
    }
    image.offset += part.length - _header;
    image.bytes.setRange(offset, image.offset, part, _header);
    if (image.offset != total) return null;
    discardPartial();
    _latest = stamp;
    return Clip.parse(image.bytes);
  }
}

class _IncomingImage {
  _IncomingImage(this.stamp, this.id, int length) : bytes = Uint8List(length);
  final int stamp;
  final String id;
  final Uint8List bytes;
  int offset = 0;
}
