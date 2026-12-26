import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/content/bili_dynamic_service.dart';
import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/security/dpapi_secret_store.dart';
import 'package:bilipure/core/storage/account_cache_store.dart';
import 'package:bilipure/core/storage/account_vault_store.dart';
import 'package:bilipure/core/storage/app_storage.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/dynamic_item.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/saved_account.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/dynamic_providers.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/providers/storage_provider.dart';
import 'package:bilipure/ui/pages/vip/vip_page.dart';
import 'package:bilipure/ui/widgets/account_popover.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemCipher implements SecretCipher {
  @override
  bool get isSupported => true;

  @override
  Future<Uint8List> protect(String plaintext, {required String entropy}) async {
    final bytes = utf8.encode(plaintext);
    final key = utf8.encode(entropy);
    return Uint8List.fromList([
      for (var i = 0; i < bytes.length; i++) bytes[i] ^ key[i % key.length],
    ]);
  }

  @override
  Future<String> unprotect(Uint8List ciphertext, {required String entropy}) async {
    final key = utf8.encode(entropy);
    return utf8.decode([
      for (var i = 0; i < ciphertext.length; i++)
        ciphertext[i] ^ key[i % key.length],
    ]);
  }
}

class _FakeAuthService extends AuthService {
  _FakeAuthService(super.client);

  Account? activeNavAccount;
  final Map<String, Object> verifyResponses = {};

  @override
  Future<Account?> account({CancelToken? cancelToken}) async => activeNavAccount;

  @override
  Future<AccountStats> stats({CancelToken? cancelToken}) async =>
      const AccountStats(following: 1, followers: 2, dynamicCount: 3);

  @override
  Future<Account> verifyCookies(
    List<Cookie> cookies, {
    CancelToken? cancelToken,
  }) async {
    final sess = cookies
        .firstWhere(
          (c) => c.name == 'SESSDATA',
          orElse: () => Cookie('SESSDATA', ''),
        )
        .value;
    final outcome = verifyResponses[sess];
    if (outcome is Account) return outcome;
    if (outcome != null) throw outcome;
    throw const BiliApiException(-101, '登录状态已过期');
  }
}

class _StubProfileService implements ProfileService {
  @override
  Future<ProfileInfo> info(int mid, {CancelToken? cancelToken}) async =>
      ProfileInfo(
        mid: mid,
        name: mid == 111 ? '账号A' : '账号B',
        face: '',
        sign: '签名$mid',
        level: 6,
        isVip: mid == 111,
        vipLabel: mid == 111 ? '年度大会员' : '',
        following: false,
        followingCount: 1,
        follower: 2,
        likeCount: 0,
        archiveCount: 0,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingDynamicService implements BiliDynamicService {
  int feedCalls = 0;

  @override
  Future<DynamicFeedPage> feed({String type = 'all', String offset = ''}) async {
    feedCalls++;
    return const DynamicFeedPage(items: [], offset: '', hasMore: false);
  }

  @override
  Future<DynamicUpdateStatus> updateStatus({String baseline = ''}) async =>
      const DynamicUpdateStatus(baseline: '', updateCount: 0);

  @override
  Future<int> unreadCount(int mid) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingLiveService implements BiliLiveService {
  int followedCalls = 0;

  @override
  Future<List<LiveRoom>> followedRooms({int pageSize = 50}) async {
    followedCalls++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _accountA = Account(
  mid: 111,
  name: '账号A',
  avatarUrl: '',
  vip: VipInfo(type: 2, status: 1, labelText: '年度大会员', labelTheme: 'annual_vip'),
);

const _accountB = Account(
  mid: 222,
  name: '账号B',
  avatarUrl: '',
  vip: VipInfo(type: 0, status: 0),
);

List<Cookie> _cookiesFor(int mid, String sess, String jct) => [
  Cookie('SESSDATA', sess)
    ..domain = '.bilibili.com'
    ..path = '/',
  Cookie('bili_jct', jct)
    ..domain = '.bilibili.com'
    ..path = '/',
  Cookie('DedeUserID', '$mid')
    ..domain = '.bilibili.com'
    ..path = '/',
];

void main() {
  late Directory tempDir;
  late CookieService cookies;
  late _FakeAuthService auth;
  late AccountVaultStore vault;
  late AccountCacheStore cache;
  late _CountingDynamicService dynamicService;
  late _CountingLiveService liveService;
  late ProviderContainer container;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kirami-multi-account-');
    cookies = CookieService(CookieJar());
    await cookies.saveBuvid3('BUVID3-DEVICE');
    await cookies.saveBuvid4('BUVID4-DEVICE');
    await cookies.replaceSession(_cookiesFor(111, 'sess-a', 'jct-a'), refreshToken: 'rt-a');
    auth = _FakeAuthService(BiliDioClient(cookies: cookies))
      ..activeNavAccount = _accountA
      ..verifyResponses['sess-a'] = _accountA
      ..verifyResponses['sess-b'] = _accountB;
    vault = AccountVaultStore(directory: tempDir, cipher: _MemCipher());
    cache = AccountCacheStore(directory: tempDir);
    dynamicService = _CountingDynamicService();
    liveService = _CountingLiveService();
    container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWith((ref) async => auth),
        accountVaultStoreProvider.overrideWithValue(vault),
        accountCacheStoreProvider.overrideWithValue(cache),
        profileServiceProvider.overrideWith((ref) async => _StubProfileService()),
        dynamicServiceProvider.overrideWith((ref) async => dynamicService),
        liveServiceProvider.overrideWith((ref) async => liveService),
      ],
    );
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    container.dispose();
    auth.client.close();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (await tempDir.exists()) {
      await AppStorage.retryFileSystem(() => tempDir.delete(recursive: true));
    }
  });

  Future<void> flush() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }

  Future<void> waitUntil(
    bool Function() predicate, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!predicate()) {
      if (DateTime.now().isAfter(deadline)) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('auto-records startup account, preserves both on login, switches cleanly and invalidates feeds', () async {
    container.listen(dynamicFeedProvider, (_, _) {});
    container.listen(followedLiveProvider, (_, _) {});
    container.listen(savedAccountsProvider, (_, _) {});
    final account = await container.read(accountProvider.future);
    expect(account?.mid, 111);
    await flush();
    await container.read(dynamicFeedProvider.future);
    await container.read(followedLiveProvider.future);
    expect(dynamicService.feedCalls, 1);
    expect(liveService.followedCalls, 1);

    // Account A was auto-recorded with its encrypted session.
    await waitUntil(() {
      final list = container.read(savedAccountsProvider).asData?.value ?? const [];
      return list.length == 1 && list.single.mid == 111 && list.single.hasSession;
    });
    var saved = container.read(savedAccountsProvider).asData?.value ?? const [];
    expect(saved.map((e) => e.mid), [111]);
    expect(saved.single.hasSession, isTrue);

    // Log in Account B (overwrites active jar just like QrLoginController).
    await cookies.replaceSession(_cookiesFor(222, 'sess-b', 'jct-b'), refreshToken: 'rt-b');
    container.read(accountProvider.notifier).authenticated(_accountB);
    await waitUntil(() {
      final list = container.read(savedAccountsProvider).asData?.value ?? const [];
      return list.map((e) => e.mid).toSet().containsAll({111, 222}) &&
          list.every((e) => e.hasSession);
    });
    saved = container.read(savedAccountsProvider).asData!.value;
    expect(saved.map((e) => e.mid).toSet(), {111, 222});

    // Switch back from B -> A.
    final result = await container.read(accountProvider.notifier).switchAccount(111);
    expect(result.status, AccountSwitchStatus.switched);
    expect(container.read(accountProvider).asData?.value?.mid, 111);
    expect(await cookies.read('SESSDATA'), 'sess-a');
    expect(await cookies.readRefreshToken(), 'rt-a');
    expect(await cookies.read('buvid3'), 'BUVID3-DEVICE');
    expect(await cookies.read('buvid4'), 'BUVID4-DEVICE');

    // Feed/followed-live providers were invalidated and refetch for Account A.
    await container.read(dynamicFeedProvider.future);
    await container.read(followedLiveProvider.future);
    expect(dynamicService.feedCalls, greaterThanOrEqualTo(2));
    expect(liveService.followedCalls, greaterThanOrEqualTo(2));
  });

  test('expired and network-failing switch keep current account intact', () async {
    container.listen(savedAccountsProvider, (_, _) {});
    await container.read(accountProvider.future);
    await flush();
    await vault.saveSession(
      222,
      SavedSessionSnapshot(
        cookies: [for (final c in _cookiesFor(222, 'sess-b', 'jct-b')) SavedCookieEntry.fromCookie(c)],
      ),
    );
    await vault.upsertRecord(_accountB, hasSession: true, sessionExpired: false);

    // Network failure must NOT mark B expired or drop A.
    auth.verifyResponses['sess-b'] = StateError('timeout');
    final netFail = await container.read(accountProvider.notifier).switchAccount(222);
    expect(netFail.status, AccountSwitchStatus.networkError);
    expect(container.read(accountProvider).asData?.value?.mid, 111);
    expect(await cookies.read('SESSDATA'), 'sess-a');
    expect((await vault.loadIndex()).findByMid(222)!.sessionExpired, isFalse);

    // -101 marks B expired and keeps A untouched.
    auth.verifyResponses['sess-b'] = const BiliApiException(-101, '账号未登录');
    final expired = await container.read(accountProvider.notifier).switchAccount(222);
    expect(expired.status, AccountSwitchStatus.expired);
    expect(container.read(accountProvider).asData?.value?.mid, 111);
    expect(await cookies.read('SESSDATA'), 'sess-a');
    expect((await vault.loadIndex()).findByMid(222)!.sessionExpired, isTrue);
  });

  test('signOut keeps saved accounts for 1-click return; removeSavedAccount cleans active only when matched', () async {
    container.listen(savedAccountsProvider, (_, _) {});
    await container.read(accountProvider.future);
    await flush();
    await cookies.replaceSession(_cookiesFor(222, 'sess-b', 'jct-b'));
    container.read(accountProvider.notifier).authenticated(_accountB);
    await flush();

    await container.read(accountProvider.notifier).signOut();
    expect(container.read(accountProvider).asData?.value, isNull);
    expect(await cookies.read('SESSDATA'), isNull);
    expect((await vault.loadIndex()).accounts.map((e) => e.mid).toSet(), {111, 222});

    // Switch right back into Account A while signed out!
    final back = await container.read(accountProvider.notifier).switchAccount(111);
    expect(back.status, AccountSwitchStatus.switched);
    expect(container.read(accountProvider).asData?.value?.mid, 111);

    // Removing non-active B keeps A signed in.
    await container.read(accountProvider.notifier).removeSavedAccount(222);
    expect(container.read(accountProvider).asData?.value?.mid, 111);
    expect((await vault.loadIndex()).accounts.map((e) => e.mid), [111]);

    // Removing active A signs out and empties list.
    await container.read(accountProvider.notifier).removeSavedAccount(111);
    expect(container.read(accountProvider).asData?.value, isNull);
    expect((await vault.loadIndex()).accounts, isEmpty);
  });

  Future<void> waitInWidgetTest(
    WidgetTester tester,
    bool Function() predicate, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!predicate()) {
      if (DateTime.now().isAfter(deadline)) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
  }

  testWidgets('account popover inline switcher switches accounts and returns cleanly', (tester) async {
    await tester.runAsync(() async {
      container.listen(savedAccountsProvider, (_, _) {});
      await container.read(accountProvider.future);
      await flush();
      await vault.saveSession(
        222,
        SavedSessionSnapshot(
          cookies: [for (final c in _cookiesFor(222, 'sess-b', 'jct-b')) SavedCookieEntry.fromCookie(c)],
        ),
      );
      await vault.upsertRecord(_accountB, hasSession: true);
      await container.read(savedAccountsProvider.notifier).reload();
    });

    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showAccountPopover(context, ref, _accountA),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('account-popover'))).width, 376);

    await tester.tap(find.byKey(const Key('account-popover-switch')));
    await tester.runAsync(flush);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-popover-switcher')), findsOneWidget);
    expect(find.byKey(const Key('saved-account-111')), findsOneWidget);
    expect(find.byKey(const Key('saved-account-222')), findsOneWidget);
    expect(find.byKey(const Key('saved-account-add')), findsOneWidget);

    await tester.tap(find.byKey(const Key('saved-account-222')));
    await waitInWidgetTest(
      tester,
      () =>
          container.read(accountProvider).asData?.value?.mid == 222 &&
          !tester.any(find.byType(PiliLoader)),
    );
    await tester.pumpAndSettle();
    expect(container.read(accountProvider).asData?.value?.mid, 222);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  });

  testWidgets('VIP page shows recorded accounts card in both signed-out and narrow view', (tester) async {
    await tester.runAsync(() async {
      container.listen(savedAccountsProvider, (_, _) {});
      await container.read(accountProvider.future);
      await waitUntil(() {
        final list = container.read(savedAccountsProvider).asData?.value ?? const [];
        return list.length == 1 && list.single.hasSession;
      });
      await container.read(accountProvider.notifier).signOut();
      await flush();
    });

    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: const Scaffold(body: VipPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vip-saved-accounts-card')), findsOneWidget);
    expect(find.byKey(const Key('saved-account-111')), findsOneWidget);
    await tester.tap(find.byKey(const Key('saved-account-111')));
    await waitInWidgetTest(
      tester,
      () =>
          container.read(accountProvider).asData?.value?.mid == 111 &&
          !tester.any(find.byType(PiliLoader)),
    );
    await tester.pumpAndSettle();
    expect(container.read(accountProvider).asData?.value?.mid, 111);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  });
}
