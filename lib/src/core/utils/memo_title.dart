import 'package:characters/characters.dart';

final _lineBreak = RegExp(r'[\r\n]');
final _nonSpace = RegExp(r'[^\s\u0085]');

String deriveMemoTitle(String content) {
  final start = content.indexOf(_nonSpace);
  if (start < 0) return '未命名备忘录';
  final line = _lineAt(content, start);
  // Truncate only for display, never split a composed emoji or surrogate pair.
  final title = line.characters.take(64).toString();
  return title.length < line.length ? '$title…' : title;
}

String _lineAt(String text, int start) {
  final end = text.indexOf(_lineBreak, start);
  return text.substring(start, end < 0 ? text.length : end).trimRight();
}

String memoPreview(String content) {
  // Locate both lines before slicing so the rest of a long note is never copied.
  final title = content.indexOf(_nonSpace);
  if (title < 0) return '';
  final end = content.indexOf(_lineBreak, title);
  if (end < 0) return '';
  final start = content.indexOf(_nonSpace, end + 1);
  if (start < 0) return '';
  return _lineAt(content, start).characters.take(160).toString();
}
