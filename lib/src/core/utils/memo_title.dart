import 'package:characters/characters.dart';

String deriveMemoTitle(String content) {
  final line = _firstLine(content.trimLeft());
  if (line.isEmpty) return '未命名备忘录';
  // Truncate only for display, never split a composed emoji or surrogate pair.
  final title = line.characters.take(64).toString();
  return title.length < line.length ? '$title…' : title;
}

String _firstLine(String text) {
  final end = text.indexOf(RegExp(r'[\r\n]'));
  return (end < 0 ? text : text.substring(0, end)).trimRight();
}

String memoPreview(String content) {
  final text = content.trimLeft();
  final end = text.indexOf(RegExp(r'[\r\n]'));
  if (end < 0) return '';
  final body = _firstLine(text.substring(end + 1).trimLeft());
  // Keep the platform text layout bounded even for very long pasted notes.
  return body.characters.take(160).toString();
}
