import 'package:flutter/services.dart';
import '../domain/memo_image.dart';

Future<MemoImage?> importNoteImage(bool paste) async {
  const channel = MethodChannel('memoir/images');
  try {
    final data = await channel.invokeMethod<Uint8List>(
      paste ? 'paste' : 'pick',
    );
    return data == null ? null : MemoImage.create(data);
  } on MissingPluginException {
    if (paste) return null;
    rethrow;
  }
}
