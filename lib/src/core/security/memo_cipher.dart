import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'secure_key_store.dart';

class MemoCipherException implements Exception {
  const MemoCipherException(this.message, [this.cause]);
  final String message;
  final Object? cause;
  @override
  String toString() => 'MemoCipherException: $message';
}

class MemoCipher {
  MemoCipher({required this._keyStore});
  static const _keyName = 'memoir.memo_store.aes_key.v1';
  final SecureKeyStore _keyStore;
  final Cipher _algorithm = AesGcm.with256bits();
  Future<SecretKey>? _cachedKey;

  Future<String> encrypt(String clearText, {int format = 1}) async {
    final box = await _algorithm.encrypt(
      utf8.encode(clearText),
      secretKey: await _secretKey(create: true),
      aad: utf8.encode('memoir.local.memo_store.v$format'),
    );
    return jsonEncode({
      'version': format,
      'nonce': base64Encode(box.nonce),
      'cipherText': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  }

  Future<String> decrypt(String envelope, {int format = 1}) async {
    try {
      final json = jsonDecode(envelope) as Map<String, dynamic>;
      if (json['version'] != format) {
        throw const MemoCipherException('不支持的本地加密数据版本');
      }
      final box = SecretBox(
        base64Decode(json['cipherText'] as String),
        nonce: base64Decode(json['nonce'] as String),
        mac: Mac(base64Decode(json['mac'] as String)),
      );
      if (box.nonce.length != 12 || box.mac.bytes.length != 16) {
        throw const MemoCipherException('本地加密数据不完整');
      }
      return utf8.decode(
        await _algorithm.decrypt(
          box,
          secretKey: await _secretKey(create: false),
          aad: utf8.encode('memoir.local.memo_store.v$format'),
        ),
      );
    } on MemoCipherException {
      rethrow;
    } catch (error) {
      throw MemoCipherException('本地备忘录无法解密或完整性校验失败', error);
    }
  }

  Future<SecretKey> _secretKey({required bool create}) async {
    final pending = _cachedKey ??= _loadKey(create);
    try {
      return await pending;
    } catch (_) {
      // A locked Keychain can become available on retry.
      if (identical(_cachedKey, pending)) _cachedKey = null;
      rethrow;
    }
  }

  Future<SecretKey> _loadKey(bool create) async {
    final encoded = await _keyStore.read(_keyName);
    if (encoded != null) {
      try {
        final bytes = base64Decode(encoded);
        if (bytes.length != 32) throw const FormatException();
        return SecretKey(bytes);
      } catch (error) {
        throw MemoCipherException('本地安全存储中的密钥无效', error);
      }
    }
    // Missing key + existing ciphertext is a recovery problem, never a reason
    // to replace the original key or start over with an empty library.
    if (!create) throw const MemoCipherException('缺少解密所需的本地密钥');
    final key = await _algorithm.newSecretKey();
    final value = base64Encode(await key.extractBytes());
    await _keyStore.write(_keyName, value);
    if (await _keyStore.read(_keyName) != value) {
      throw const MemoCipherException('无法验证本地密钥');
    }
    return key;
  }
}
