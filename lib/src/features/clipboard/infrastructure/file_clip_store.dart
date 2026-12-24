import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/secure_key_store.dart';
import '../domain/clip.dart';

/// Small authenticated manifest + immutable encrypted items, outside the
/// notebook. Appending never loads or re-encrypts the previous 100 images.
class FileClipStore implements ClipStore {
  FileClipStore(this.directory, this.keys);
  final Directory directory;
  final SecureKeyStore keys;
  static const _keyName = 'memoir.clipboard.history.v1';
  static final _validId = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  );
  Uint8List? _key;

  File get _index => File.fromUri(directory.uri.resolve('index.enc'));
  File _item(String id) {
    if (!_validId.hasMatch(id)) throw const FormatException();
    return File.fromUri(directory.uri.resolve('$id.enc'));
  }

  Future<Uint8List> _secret({bool create = false}) async {
    if (_key case final value?) return value;
    var encoded = await keys.read(_keyName);
    if (encoded == null) {
      if (!create) throw StateError('剪贴板历史密钥不可用');
      final key = await AesGcm.with256bits().newSecretKey();
      encoded = base64Encode(await key.extractBytes());
      await keys.write(_keyName, encoded);
      if (await keys.read(_keyName) != encoded) throw StateError('无法保存历史密钥');
    }
    final bytes = base64Decode(encoded);
    if (bytes.length != 32) throw const FormatException();
    return _key = bytes;
  }

  static Future<Uint8List> _crypt(
    Uint8List bytes,
    Uint8List key,
    String label,
    bool seal,
  ) async {
    final aes = AesGcm.with256bits();
    final secret = SecretKey(key);
    final aad = utf8.encode('memoir.local.clipboard.v1/$label');
    if (seal) {
      final box = await aes.encrypt(bytes, secretKey: secret, aad: aad);
      return box.concatenation();
    }
    final box = SecretBox.fromConcatenation(
      bytes,
      nonceLength: 12,
      macLength: 16,
    );
    final result = await aes.decrypt(box, secretKey: secret, aad: aad);
    return result is Uint8List ? result : Uint8List.fromList(result);
  }

  static Future<Uint8List> _transform(
    Uint8List bytes,
    Uint8List key,
    String label,
    bool seal,
  ) => bytes.length <= Clip.textLimit + 28
      ? _crypt(bytes, key, label, seal)
      : Isolate.run(() => _crypt(bytes, key, label, seal));

  Future<Uint8List> _decrypt(File file, String label, int maxBytes) async {
    final length = await file.length();
    if (length < 29 || length > maxBytes + 28) throw const FormatException();
    return _transform(await file.readAsBytes(), await _secret(), label, false);
  }

  Future<void> _write(File file, String label, Uint8List data) async {
    final encrypted = await _transform(data, await _secret(), label, true);
    final next = File('${file.path}.next');
    await next.writeAsBytes(encrypted, flush: true);
    await next.rename(file.path);
  }

  Future<ClipIndex> _load({bool create = false}) async {
    if (!await _index.exists()) {
      // A missing manifest must not silently orphan existing encrypted items.
      if (await directory.list().any((f) => f.path.endsWith('.enc'))) {
        throw const FormatException();
      }
      if (create) await _secret(create: true);
      return const ClipIndex();
    }
    final data =
        jsonDecode(utf8.decode(await _decrypt(_index, 'index', 32768))) as Map;
    final rows = data['entries'] as List;
    if (rows.length > ClipIndex.limit) throw const FormatException();
    final ids = <String>{};
    final entries = <ClipEntry>[];
    for (final row in rows) {
      final id = row[0] as String;
      if (!_validId.hasMatch(id) || !ids.add(id)) throw const FormatException();
      entries.add(
        ClipEntry(
          id,
          DateTime.fromMillisecondsSinceEpoch(row[1] as int),
          remote: row[2] as bool,
          image: row[3] as bool,
        ),
      );
    }
    return ClipIndex(
      enabled: data['enabled'] as bool,
      entries: List.unmodifiable(entries),
    );
  }

  Future<ClipIndex> _access([
    Future<ClipIndex> Function(ClipIndex)? update,
  ]) async {
    await directory.create(recursive: true);
    final lock = await File.fromUri(
      directory.uri.resolve('history.lock'),
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final before = await _load(create: update != null);
      if (update == null) {
        if (await _index.exists()) await _cleanup(before);
        return before;
      }
      final after = await update(before);
      if (identical(after, before)) return after;
      final json = jsonEncode({
        'enabled': after.enabled,
        'entries': [
          for (final e in after.entries)
            [e.id, e.time.millisecondsSinceEpoch, e.remote, e.image],
        ],
      });
      await _write(_index, 'index', utf8.encode(json));
      final retained = after.entries.map((e) => e.id).toSet();
      for (final entry in before.entries) {
        if (!retained.contains(entry.id)) {
          final file = _item(entry.id);
          if (await file.exists()) await file.delete();
        }
      }
      return after;
    } finally {
      await lock.close();
    }
  }

  // Complete interrupted eviction/deletion only after verifying the index.
  Future<void> _cleanup(ClipIndex current) async {
    final ids = current.entries.map((e) => e.id).toSet();
    await for (final file in directory.list(followLinks: false)) {
      if (file is! File) continue;
      final name = file.uri.pathSegments.last;
      final id = name.split('.').first;
      if (name == 'index.enc.next' ||
          (_validId.hasMatch(id) &&
              (name == '$id.enc.next' ||
                  (name == '$id.enc' && !ids.contains(id))))) {
        await file.delete();
      }
    }
  }

  @override
  Future<ClipIndex> load() async =>
      await directory.exists() ? _access() : const ClipIndex();

  @override
  Future<ClipIndex> setEnabled(bool enabled) =>
      _access((old) async => ClipIndex(enabled: enabled, entries: old.entries));

  @override
  Future<ClipIndex> append(Clip value, {required bool remote}) =>
      _access((old) async {
        if (!old.enabled) return old;
        final id = const Uuid().v4();
        final entry = ClipEntry(
          id,
          DateTime.now(),
          remote: remote,
          image: value.isImage,
        );
        await _write(_item(id), id, value.bytes);
        return ClipIndex(
          enabled: true,
          entries: List.unmodifiable([
            entry,
            ...old.entries.take(ClipIndex.limit - 1),
          ]),
        );
      });

  @override
  Future<Clip> read(ClipEntry entry) async {
    final bytes = await _decrypt(
      _item(entry.id),
      entry.id,
      entry.image ? Clip.imageLimit : Clip.textLimit,
    );
    final clip = Clip.parse(entry.image ? bytes : utf8.decode(bytes));
    if (clip == null) throw const FormatException();
    return clip;
  }

  @override
  Future<ClipIndex> remove(String id) => _access(
    (old) async => ClipIndex(
      enabled: old.enabled,
      entries: List.unmodifiable(old.entries.where((e) => e.id != id)),
    ),
  );

  @override
  Future<ClipIndex> clear() =>
      _access((old) async => ClipIndex(enabled: old.enabled));
}
