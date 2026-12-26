import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/security/dpapi_secret_store.dart';
import 'package:bilipure/core/storage/account_vault_store.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/saved_account.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeDpapiCipher implements SecretCipher {
  _FakeDpapiCipher({this.supported = true, this.failUnprotect = false});

  final bool supported;
  final bool failUnprotect;
  final List<String> seenEntropies = [];

  @override
  bool get isSupported => supported;

  @override
  Future<Uint8List> protect(
    String plaintext, {
    required String entropy,
  }) async {
    if (!supported) {
      throw const SecretStoreUnavailableException('unsupported');
    }
    seenEntropies.add(entropy);
    final raw = utf8.encode(plaintext);
    final mask = utf8.encode(entropy);
    final out = Uint8List(raw.length);
    for (var i = 0; i < raw.length; i++) {
      out[i] = raw[i] ^ mask[i % mask.length] ^ 0xA5;
    }
    return out;
  }

  @override
  Future<String> unprotect(
    Uint8List ciphertext, {
    required String entropy,
  }) async {
    if (!supported || failUnprotect) {
      throw const SecretStoreUnavailableException('decrypt failed');
    }
    final mask = utf8.encode(entropy);
    final out = Uint8List(ciphertext.length);
    for (var i = 0; i < ciphertext.length; i++) {
      out[i] = ciphertext[i] ^ mask[i % mask.length] ^ 0xA5;
    }
    return utf8.decode(out);
  }
}

SavedSessionSnapshot _snapshot(int mid, String sess, String jct, {String rt = ''}) {
  return SavedSessionSnapshot(
    cookies: [
      SavedCookieEntry(name: 'SESSDATA', value: sess, httpOnly: true),
      SavedCookieEntry(name: 'bili_jct', value: jct),
      SavedCookieEntry(name: 'DedeUserID', value: '$mid'),
    ],
    refreshToken: rt,
  );
}

Account _account(int mid, String name) => Account(
  mid: mid,
  name: name,
  avatarUrl: 'https://i0.hdslb.com/bfs/face/$mid.jpg',
  vip: const VipInfo(type: 0, status: 0),
);

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kirami-vault-test-');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('encrypts per-mid sessions and keeps plaintext index secret-free', () async {
    final cipher = _FakeDpapiCipher();
    var nowMs = 1000;
    final store = AccountVaultStore(
      directory: tempDir,
      cipher: cipher,
      now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
    );

    expect(
      await store.saveSession(101, _snapshot(101, 'secret-sess-101', 'jct-101', rt: 'rt-101')),
      isTrue,
    );
    await store.upsertRecord(
      _account(101, '账号A'),
      hasSession: true,
      sessionExpired: false,
      setActive: true,
    );
    nowMs = 2000;
    expect(
      await store.saveSession(202, _snapshot(202, 'secret-sess-202', 'jct-202', rt: 'rt-202')),
      isTrue,
    );
    await store.upsertRecord(
      _account(202, '账号B'),
      hasSession: true,
      sessionExpired: false,
      setActive: true,
    );

    expect(cipher.seenEntropies, [
      AccountVaultStore.entropyForMid(101),
      AccountVaultStore.entropyForMid(202),
    ]);

    final indexRaw = await File(
      p.join(tempDir.path, AccountVaultStore.indexFileName),
    ).readAsString();
    expect(indexRaw, isNot(contains('SESSDATA')));
    expect(indexRaw, isNot(contains('bili_jct')));
    expect(indexRaw, isNot(contains('ac_time_value')));
    expect(indexRaw, isNot(contains('secret-sess-101')));
    expect(indexRaw, isNot(contains('secret-sess-202')));
    expect(indexRaw, isNot(contains('rt-101')));
    expect(indexRaw, isNot(contains('rt-202')));

    final blob101 = await File(
      p.join(tempDir.path, 'accounts', 'vault', '101.bin'),
    ).readAsBytes();
    expect(latin1.decode(blob101), isNot(contains('secret-sess-101')));

    final index = await store.loadIndex();
    expect(index.activeMid, 202);
    expect(index.accounts.map((e) => e.mid), [202, 101]);

    final restored101 = await store.readSession(101);
    expect(restored101, isNotNull);
    expect(restored101!.refreshToken, 'rt-101');
    expect(restored101.sessionMid, 101);
    expect(
      restored101.cookies.firstWhere((c) => c.name == 'SESSDATA').value,
      'secret-sess-101',
    );
  });

  test('never writes plaintext when cipher is unsupported', () async {
    final store = AccountVaultStore(
      directory: tempDir,
      cipher: _FakeDpapiCipher(supported: false),
    );
    expect(
      await store.saveSession(101, _snapshot(101, 'secret-101', 'jct-101')),
      isFalse,
    );
    final vaultFile = File(p.join(tempDir.path, 'accounts', 'vault', '101.bin'));
    expect(await vaultFile.exists(), isFalse);
    expect(await store.readSession(101), isNull);
  });

  test('decrypt failure returns null safely and removeAccount cleans disk', () async {
    final store = AccountVaultStore(
      directory: tempDir,
      cipher: _FakeDpapiCipher(),
    );
    await store.saveSession(101, _snapshot(101, 'sess-101', 'jct-101'));
    await store.upsertRecord(_account(101, '账号A'), hasSession: true, setActive: true);

    final brokenReader = AccountVaultStore(
      directory: tempDir,
      cipher: _FakeDpapiCipher(failUnprotect: true),
    );
    expect(await brokenReader.readSession(101), isNull);

    final afterRemove = await store.removeAccount(101);
    expect(afterRemove.activeMid, isNull);
    expect(afterRemove.accounts, isEmpty);
    expect(
      await File(p.join(tempDir.path, 'accounts', 'vault', '101.bin')).exists(),
      isFalse,
    );
  });
}
