import 'dart:convert';
import 'dart:typed_data';
import 'package:uuid/uuid.dart';

/// A note references immutable image records. Only those records carry bytes.
class MemoImage {
  const MemoImage.reference(this.id) : bytes = null, load = null;
  const MemoImage.stored(this.id, this.load) : bytes = null;
  MemoImage.create(Uint8List data)
    : this.data('img_${const Uuid().v4()}', data);
  MemoImage.data(this.id, Uint8List data) : bytes = data, load = null {
    if (!validId.hasMatch(id) || !supported(data)) {
      throw const FormatException('图片格式或大小不支持');
    }
  }
  // Leave space for two layers of Base64 plus authenticated metadata in a 1 MiB HTTP request.
  static const limit = 560 * 1024;
  static final validId = RegExp(r'^img_[0-9a-f-]{36}$');
  // One UTF-16 unit per inline widget keeps cursor, IME and undo offsets stable.
  static final marker = RegExp(r'[\uE000-\uF8FF]');
  final String id;
  final Uint8List? bytes;
  final Future<Uint8List> Function()? load;
  bool get available => bytes != null || load != null;
  Future<Uint8List> read() async {
    if (!available) throw StateError('图片待同步');
    return bytes ?? await load!();
  }

  static bool supported(Uint8List data) {
    if (data.length < 24 || data.length > limit) return false;
    return (data[0] == 255 && data[1] == 216 && data[2] == 255) ||
        (data[0] == 137 && data[1] == 80 && data[2] == 78 && data[3] == 71);
  }

  static Map<String, MemoImage> references(Object? json, String text) {
    if (json == null) return const {};
    final result = <String, MemoImage>{};
    final markers = marker.allMatches(text).map((m) => m[0]!).toSet();
    for (final e in (json as Map<String, dynamic>).entries) {
      if (!markers.contains(e.key) ||
          e.value is! String ||
          !validId.hasMatch(e.value as String)) {
        throw const FormatException('图片引用无效');
      }
      result[e.key] = MemoImage.reference(e.value as String);
    }
    return result;
  }

  static MemoImage? decode(String id, Object? data) {
    if (data == null) return null;
    if (!validId.hasMatch(id)) throw const FormatException('图片编号无效');
    return MemoImage.data(id, base64Decode(data as String));
  }
}

String readableText(String content, Map<String, MemoImage> images) =>
    images.isEmpty
    ? content
    : content.replaceAllMapped(
        MemoImage.marker,
        (m) => images.containsKey(m[0]) ? '[图片]' : m[0]!,
      );
