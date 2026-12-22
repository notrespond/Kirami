import 'dart:io';

import 'package:bilipure/core/security/dpapi_secret_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeCipher implements SecretCipher {
  _FakeCipher({this.supported = true, this.throwOnUnprotect = false});

  final bool supported;
  final bool throwOnUnprotect;
  String? lastEntropy;

  @override
  bool get isSupported => supported;

  @override
  Future<Uint8List> protect(String plaintext, {required String entropy}) async {
    lastEntropy = entropy;
    // Simple reversible XOR transform solely for verifying ciphertext != plaintext.
    final bytes = plaintext.codeUnits.map((b) => (b ^ 0x5A) & 0xFF).toList();
    return Uint8List.fromList([0xD0, 0xA1, ...bytes]);
  }

  @override
  Future<String> unprotect(
    Uint8List ciphertext, {
    required String entropy,
  }) async {
    if (throwOnUnprotect) {
      throw PlatformException(code: 'dpapi_unprotect_failed');
    }
    if (ciphertext.length < 2 ||
        ciphertext[0] != 0xD0 ||
        ciphertext[1] != 0xA1 ||
        entropy != lastEntropy) {
      throw PlatformException(code: 'dpapi_unprotect_failed');
    }
    return String.fromCharCodes(
      ciphertext.sublist(2).map((b) => (b ^ 0x5A) & 0xFF),
    );
  }
}

void main() {
  test('masks API keys without exposing secrets', () {
    expect(maskApiKey(''), '');
    expect(maskApiKey('abc'), '••••');
    expect(maskApiKey('sk-1234567890abcd'), 'sk-••••abcd');
    expect(maskApiKey('my-custom-token-9876'), '••••9876');
  });

  test('writes encrypted blob, reads back plaintext, and deletes on clear', () async {
    final tempDir = await Directory.systemTemp.createTemp('kirami_dpapi_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final cipher = _FakeCipher();
    final store = FileDpapiSecretStore(directory: tempDir, cipher: cipher);

    expect(await store.read(), isNull);
    await store.write('  sk-test-secret-key-4321  ');

    final file = File('${tempDir.path}\\${FileDpapiSecretStore.defaultFileName}');
    expect(await file.exists(), isTrue);
    final diskBytes = await file.readAsBytes();
    expect(String.fromCharCodes(diskBytes), isNot(contains('sk-test-secret')));

    expect(await store.read(), 'sk-test-secret-key-4321');
    await store.clear();
    expect(await file.exists(), isFalse);
    expect(await store.read(), isNull);
  });

  test('returns null quietly when ciphertext fails to decrypt', () async {
    final tempDir = await Directory.systemTemp.createTemp('kirami_dpapi_bad_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final file = File('${tempDir.path}\\${FileDpapiSecretStore.defaultFileName}');
    await file.writeAsBytes([1, 2, 3, 4]);

    final store = FileDpapiSecretStore(
      directory: tempDir,
      cipher: _FakeCipher(throwOnUnprotect: true),
    );
    expect(await store.read(), isNull);
  });

  test('refuses plaintext fallback when DPAPI is unsupported', () async {
    final tempDir = await Directory.systemTemp.createTemp('kirami_dpapi_unsup_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final store = FileDpapiSecretStore(
      directory: tempDir,
      cipher: _FakeCipher(supported: false),
    );
    expect(store.isAvailable, isFalse);
    await expectLater(
      store.write('sk-should-not-write'),
      throwsA(isA<SecretStoreUnavailableException>()),
    );
    final file = File('${tempDir.path}\\${FileDpapiSecretStore.defaultFileName}');
    expect(await file.exists(), isFalse);
  });
}
