import 'package:flutter/services.dart';
import '../domain/memo_image.dart';

const _channel = MethodChannel('memoir/images');

Future<void> copyNoteImage(Uint8List bytes) async {
  if (await _channel.invokeMethod<bool>('copy', bytes) != true) {
    throw StateError('图片复制失败');
  }
}

Future<MemoImage?> importNoteImage(bool paste) async {
  try {
    final data = await _channel.invokeMethod<Uint8List>(
      paste ? 'paste' : 'pick',
    );
    return data == null ? null : MemoImage.create(data);
  } on MissingPluginException {
    if (paste) return null;
    rethrow;
  }
}
