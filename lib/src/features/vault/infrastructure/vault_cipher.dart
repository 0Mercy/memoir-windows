import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../domain/vault_entry.dart';
import '../domain/vault_ports.dart';

/// MEMVLT01 fixes the KDF parameters instead of taking costs from an untrusted
/// backup. Salt, wrapped key and payload are all covered by authentication.
class VaultCipher {
  static final _magic = ascii.encode('MEMVLT01');
  static final _deviceMagic = ascii.encode('MEMVLTD1');

  static bool isDevice(Uint8List data) =>
      data.length >= 8 && listEquals(data.sublist(0, 8), _deviceMagic);
  static const _prefixLength = 8 + 16;
  static const _headerLength = _prefixLength + 12 + 32 + 16;
  static final _aes = AesGcm.with256bits();
  static const _unreadable = VaultException('主密码不正确，或密码库文件已损坏。原文件未更改。');

  Future<SecretKeyData> derive(String password, Uint8List salt) =>
      Isolate.run(() => _derive(password, salt));

  static Future<SecretKeyData> _derive(String password, Uint8List salt) async {
    final kdf = Argon2id(
      memory: 19456,
      parallelism: 1,
      iterations: 2,
      hashLength: 32,
    );
    final input = SecretKeyData(
      utf8.encode(password),
      overwriteWhenDestroyed: true,
    );
    try {
      final result = await kdf.deriveKey(secretKey: input, nonce: salt);
      try {
        return (await result.extract()).copy();
      } finally {
        result.destroy();
      }
    } finally {
      input.destroy();
    }
  }

  static SecretBox _box(Uint8List data) =>
      SecretBox.fromConcatenation(data, nonceLength: 12, macLength: 16);

  VaultKey fromFaceKey(Uint8List data, Uint8List key) {
    if (key.length != 32 ||
        data.length <= _headerLength + 28 ||
        !listEquals(data.take(8).toList(), _magic)) {
      throw _unreadable;
    }
    return VaultKey._(
      SecretKeyData(Uint8List.fromList(key), overwriteWhenDestroyed: true),
      data.sublist(0, _headerLength),
    );
  }

  Future<VaultKey> newKey(String password) => _create(password: password);

  Future<VaultKey> newDeviceKey(Uint8List device) => _create(device: device);

  Future<VaultKey> _create({String? password, Uint8List? device}) async {
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List.generate(16, (_) => random.nextInt(256)),
    );
    final prefix = Uint8List.fromList([
      ...(device == null ? _magic : _deviceMagic),
      ...salt,
    ]);
    final wrapping = device == null
        ? await derive(password!, salt)
        : SecretKeyData(device, overwriteWhenDestroyed: true);
    final dataKey = SecretKeyData.random(length: 32);
    try {
      final wrapped = await _aes.encrypt(
        dataKey.bytes,
        secretKey: wrapping,
        aad: prefix,
      );
      return VaultKey._(
        dataKey,
        Uint8List.fromList([...prefix, ...wrapped.concatenation()]),
      );
    } catch (_) {
      dataKey.destroy();
      rethrow;
    } finally {
      wrapping.destroy();
    }
  }

  Future<VaultKey> unwrap(Uint8List encrypted, String password) =>
      _unwrap(encrypted, password: password);

  Future<VaultKey> unwrapDevice(Uint8List encrypted, Uint8List device) =>
      _unwrap(encrypted, device: device);

  Future<VaultKey> _unwrap(
    Uint8List encrypted, {
    String? password,
    Uint8List? device,
  }) async {
    if (encrypted.length > maxVaultSize ||
        encrypted.length <= _headerLength + 28 ||
        !listEquals(
          encrypted.sublist(0, 8),
          device == null ? _magic : _deviceMagic,
        )) {
      throw const VaultException('文件不完整或版本不支持。请使用 Memoir 加密备份。');
    }
    final wrapping = device == null
        ? await derive(password!, encrypted.sublist(8, _prefixLength))
        : SecretKeyData(device, overwriteWhenDestroyed: true);
    try {
      final bytes = await _aes.decrypt(
        _box(encrypted.sublist(_prefixLength, _headerLength)),
        secretKey: wrapping,
        aad: encrypted.sublist(0, _prefixLength),
      );
      return VaultKey._(
        SecretKeyData(bytes, overwriteWhenDestroyed: true),
        encrypted.sublist(0, _headerLength),
      );
    } on SecretBoxAuthenticationError {
      if (device != null) throw const VaultException('本机密钥不匹配或文件已损坏，原文件未更改。');
      throw _unreadable;
    } finally {
      wrapping.destroy();
    }
  }
}

class VaultKey {
  VaultKey._(this._key, this._header);
  final SecretKeyData _key;
  final Uint8List _header;

  Uint8List copyForFaceID() => Uint8List.fromList(_key.bytes);

  void destroy() => _key.destroy();

  Future<Uint8List> seal(List<VaultEntry> entries) async {
    final plain = utf8.encode(
      jsonEncode({'entries': entries.map((e) => e.toJson()).toList()}),
    );
    try {
      if (plain.length + _header.length + 28 > maxVaultSize) {
        throw const VaultException('密码库已超过 8 MiB，请缩短或移除部分内容。');
      }
      final box = await VaultCipher._aes.encrypt(
        plain,
        secretKey: _key,
        aad: _header,
      );
      final data =
          (BytesBuilder(copy: false)
                ..add(_header)
                ..add(box.concatenation()))
              .takeBytes();
      final check = await _decrypt(data);
      try {
        if (!listEquals(check, plain)) throw const VaultException('写入前校验失败。');
      } finally {
        check.fillRange(0, check.length, 0);
      }
      return data;
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }

  Future<List<int>> _decrypt(Uint8List data) => VaultCipher._aes.decrypt(
    VaultCipher._box(Uint8List.sublistView(data, _header.length)),
    secretKey: _key,
    aad: data.sublist(0, _header.length),
  );

  Future<List<VaultEntry>> open(Uint8List data) async {
    try {
      final plain = await _decrypt(data);
      try {
        final json = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
        final ids = <String>{};
        final entries = (json['entries'] as List)
            .cast<Map<String, dynamic>>()
            .map(VaultEntry.fromJson)
            .toList();
        if (entries.any((e) => !ids.add(e.id))) throw const FormatException();
        return entries;
      } finally {
        plain.fillRange(0, plain.length, 0);
      }
    } catch (_) {
      throw VaultCipher._unreadable;
    }
  }
}
