import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../storage/app_storage.dart';

/// Platform-backed encrypted storage for user secrets (API keys).
///
/// Secrets are never written into `settings.json`, logs, or cache directories.
abstract interface class SecretStore {
  bool get isAvailable;
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

/// Low-level cipher abstraction so tests can substitute an in-memory codec.
abstract interface class SecretCipher {
  bool get isSupported;
  Future<Uint8List> protect(String plaintext, {required String entropy});
  Future<String> unprotect(Uint8List ciphertext, {required String entropy});
}

/// Formats an API key for display without exposing its secret body.
String maskApiKey(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.length <= 6) return '••••';
  final tail = trimmed.substring(trimmed.length - 4);
  if (trimmed.startsWith('sk-') && trimmed.length >= 10) {
    return 'sk-••••$tail';
  }
  return '••••$tail';
}

/// Windows DPAPI cipher backed by `windows/runner/secret_store_bridge.cpp`.
///
/// Never silently falls back to plaintext on non-Windows platforms or failures.
class MethodChannelDpapiCipher implements SecretCipher {
  const MethodChannelDpapiCipher({
    this.channel = const MethodChannel('bilipure/secret_store'),
  });

  final MethodChannel channel;

  @override
  bool get isSupported => !kIsWeb && Platform.isWindows;

  @override
  Future<Uint8List> protect(
    String plaintext, {
    required String entropy,
  }) async {
    if (!isSupported) {
      throw const SecretStoreUnavailableException('当前平台不支持系统 DPAPI 加密');
    }
    final result = await channel.invokeMethod<Uint8List>('protect', {
      'plaintext': plaintext,
      'entropy': entropy,
    });
    if (result == null || result.isEmpty) {
      throw const SecretStoreUnavailableException('加密返回结果为空');
    }
    return result;
  }

  @override
  Future<String> unprotect(
    Uint8List ciphertext, {
    required String entropy,
  }) async {
    if (!isSupported) {
      throw const SecretStoreUnavailableException('当前平台不支持系统 DPAPI 解密');
    }
    final result = await channel.invokeMethod<String>('unprotect', {
      'ciphertext': ciphertext,
      'entropy': entropy,
    });
    if (result == null) {
      throw const SecretStoreUnavailableException('解密返回结果为空');
    }
    return result;
  }
}

class SecretStoreUnavailableException implements Exception {
  const SecretStoreUnavailableException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Stores a single API key as a DPAPI-encrypted binary blob in its own file
/// (`translator_api_key.bin`) under the Kirami data root.
class FileDpapiSecretStore implements SecretStore {
  FileDpapiSecretStore({
    this.directory,
    this.fileName = defaultFileName,
    this.entropy = defaultEntropy,
    SecretCipher? cipher,
  }) : _cipher = cipher ?? const MethodChannelDpapiCipher();

  static const String defaultFileName = 'translator_api_key.bin';
  static const String defaultEntropy = 'kirami.subtitle_translator.api_key.v1';
  static const int _maxCipherBytes = 256 * 1024;

  final Directory? directory;
  final String fileName;
  final String entropy;
  final SecretCipher _cipher;

  @override
  bool get isAvailable => _cipher.isSupported;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, fileName));
  }

  @override
  Future<String?> read() async {
    if (!isAvailable) return null;
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > _maxCipherBytes) return null;
      final plain = await _cipher.unprotect(bytes, entropy: entropy);
      final trimmed = plain.trim();
      return trimmed.isEmpty ? null : trimmed;
    } on PlatformException {
      // Ciphertext from another Windows account/machine or a corrupt blob.
      return null;
    } on MissingPluginException {
      return null;
    } on SecretStoreUnavailableException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String value) async {
    if (!isAvailable) {
      throw const SecretStoreUnavailableException('当前平台不支持系统 DPAPI 加密存储');
    }
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await clear();
      return;
    }
    final cipher = await _cipher.protect(trimmed, entropy: entropy);
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(cipher, flush: true);
    try {
      await AppStorage.retryFileSystem(() async {
        if (await file.exists()) {
          await file.delete();
        }
        await temp.rename(file.path);
      });
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> clear() async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    for (final target in [file, temp]) {
      try {
        if (await target.exists()) {
          await AppStorage.retryFileSystem(() => target.delete());
        }
      } on FileSystemException catch (error) {
        if (kDebugMode) {
          debugPrint('[secret-store] failed to delete ${target.path}: $error');
        }
      }
    }
  }
}
