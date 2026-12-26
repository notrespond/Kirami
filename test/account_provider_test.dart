import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/security/dpapi_secret_store.dart';
import 'package:bilipure/core/storage/account_cache_store.dart';
import 'package:bilipure/core/storage/account_vault_store.dart';
import 'package:bilipure/core/storage/app_storage.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/providers/storage_provider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoopCipher implements SecretCipher {
  @override
  bool get isSupported => false;

  @override
  Future<Uint8List> protect(String plaintext, {required String entropy}) =>
      Future.error(const SecretStoreUnavailableException('noop'));

  @override
  Future<String> unprotect(Uint8List ciphertext, {required String entropy}) =>
      Future.error(const SecretStoreUnavailableException('noop'));
}

class _StubProfileService implements ProfileService {
  @override
  Future<ProfileInfo> info(int mid, {CancelToken? cancelToken}) async =>
      ProfileInfo(
        mid: mid,
        name: '测试',
        face: '',
        sign: '',
        level: 0,
        isVip: false,
        vipLabel: '',
        following: false,
        followingCount: 0,
        follower: 0,
        likeCount: 0,
        archiveCount: 0,
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ControlledAuth extends AuthService {
  ControlledAuth(super.client);
  final calls = <Completer<Account?>>[];
  @override
  Future<Account?> account({CancelToken? cancelToken}) {
    final call = Completer<Account?>();
    calls.add(call);
    return call.future;
  }
}

void main() {
  const account = Account(
    mid: 1,
    name: '测试',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
  late Directory tempDir;
  late ControlledAuth auth;
  late ProviderContainer container;
  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kirami-acct-provider-');
    auth = ControlledAuth(BiliDioClient(cookies: CookieService(CookieJar())));
    container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith((ref) async => auth),
        accountCacheStoreProvider.overrideWithValue(
          AccountCacheStore(directory: tempDir),
        ),
        accountVaultStoreProvider.overrideWithValue(
          AccountVaultStore(directory: tempDir, cipher: _NoopCipher()),
        ),
        profileServiceProvider.overrideWith((ref) async => _StubProfileService()),
      ],
    );
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    container.dispose();
    auth.client.close();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    if (await tempDir.exists()) {
      await AppStorage.retryFileSystem(() => tempDir.delete(recursive: true));
    }
  });
  Future<void> tick() => Future<void>.delayed(Duration.zero);

  test('late initial nav cannot overwrite a QR-confirmed account', () async {
    container.listen(accountProvider, (_, _) {});
    await tick();
    container.read(accountProvider.notifier).authenticated(account);
    auth.calls.single.complete(null);
    await tick();
    expect(container.read(accountProvider).asData!.value!.mid, 1);
  });

  test(
    'late initial network error cannot overwrite QR-confirmed account',
    () async {
      container.listen(accountProvider, (_, _) {});
      await tick();
      container.read(accountProvider.notifier).authenticated(account);
      auth.calls.single.completeError(StateError('old request failed'));
      await tick();
      expect(container.read(accountProvider).asData!.value!.mid, 1);
    },
  );

  test(
    'old refresh cannot sign an account back in after local logout',
    () async {
      container.listen(accountProvider, (_, _) {});
      await tick();
      auth.calls.single.complete(account);
      await container.read(accountProvider.future);
      final refresh = container.read(accountProvider.notifier).refresh();
      await tick();
      expect(container.read(accountProvider.notifier).lastAccount, account);
      container.read(accountProvider.notifier).signedOut();
      auth.calls.last.complete(account);
      await refresh;
      expect(container.read(accountProvider).asData!.value, isNull);
      expect(container.read(accountProvider.notifier).lastAccount, isNull);
    },
  );
}
