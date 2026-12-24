import 'dart:convert';
import 'dart:typed_data';

/// Only plain strings and bounded still images cross the desktop bridge.
/// Files, URLs to files and rich pasteboard objects are never dereferenced.
class Clip {
  const Clip._(this.data);
  final Object data;
  bool get isImage => data is Uint8List;
  Uint8List get bytes => switch (data) {
    Uint8List image => image,
    _ => utf8.encode(data as String),
  };

  static const textLimit = 64 * 1024;
  static const imageLimit = 2 * 1024 * 1024;
  static const maxSide = 4096;

  static Clip? parse(Object? data) {
    if (data is String) {
      if (data.isEmpty ||
          data.length > textLimit ||
          data.contains('\u0000') ||
          utf8.encode(data).length > textLimit) {
        return null;
      }
      return Clip._(data);
    }
    if (data is Uint8List && _validImage(data)) return Clip._(data);
    return null;
  }

  // Check dimensions before handing an authenticated but possibly damaged
  // payload to an OS decoder or asking Flutter for a thumbnail.
  static bool _validImage(Uint8List image) {
    if (image.length < 24 || image.length > imageLimit) return false;
    bool fits(int w, int h) => w > 0 && h > 0 && w <= maxSide && h <= maxSide;
    final bytes = ByteData.sublistView(image);
    if (bytes.getUint32(0) == 0x89504e47 &&
        bytes.getUint32(4) == 0x0d0a1a0a &&
        bytes.getUint32(8) == 13 &&
        bytes.getUint32(12) == 0x49484452) {
      return fits(bytes.getUint32(16), bytes.getUint32(20));
    }
    if (bytes.getUint16(0) != 0xffd8) return false;
    var p = 2;
    while (p + 4 <= image.length && image[p] == 0xff) {
      final marker = image[p + 1];
      final size = bytes.getUint16(p + 2);
      if (size < 2 || p + 2 + size > image.length || marker == 0xda) {
        return false;
      }
      if (marker == 0xc0 || marker == 0xc1 || marker == 0xc2) {
        return size >= 8 &&
            fits(bytes.getUint16(p + 7), bytes.getUint16(p + 5));
      }
      p += 2 + size;
    }
    return false;
  }
}

class ClipEntry {
  const ClipEntry(
    this.id,
    this.time, {
    required this.remote,
    required this.image,
  });
  final String id;
  final DateTime time;
  final bool remote;
  final bool image;
}

class ClipIndex {
  const ClipIndex({this.enabled = false, this.entries = const []});
  static const limit = 100;
  final bool enabled;
  final List<ClipEntry> entries;
}

abstract interface class ClipStore {
  Future<ClipIndex> load();
  Future<ClipIndex> setEnabled(bool enabled);
  Future<ClipIndex> append(Clip value, {required bool remote});
  Future<ClipIndex> remove(String id);
  Future<ClipIndex> clear();
  Future<Clip> read(ClipEntry entry);
}
