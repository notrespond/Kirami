import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/auth/auth_service.dart';
import '../core/auth/password_auth_service.dart';
import '../core/storage/account_cache_store.dart';
import '../models/account.dart';
import '../models/profile_info.dart';
import 'app_providers.dart';
import 'profile_provider.dart';
import 'storage_provider.dart';

final authServiceProvider = FutureProvider<AuthService>(
  (ref) async => AuthService(await ref.watch(biliClientProvider.future)),
);

final passwordAuthServiceProvider = FutureProvider.autoDispose<PasswordAuthService>(
  (ref) async {
    final client = await ref.watch(biliClientProvider.future);
    final window = ref.read(desktopWindowProvider);
    final service = PasswordAuthService(
      client,
      onBringAppToFront: window.bringToFront,
    );
    ref.onDispose(service.dispose);
    return service;
  },
);

final accountProvider = AsyncNotifierProvider<AccountController, Account?>(
  AccountController.new,
);

class AccountController extends AsyncNotifier<Account?> {
  int _revision = 0;
  Account? lastAccount;

  @override
  Future<Account?> build() async {
    final revision = ++_revision;
    lastAccount = null;
    final token = CancelToken();
    ref.onDispose(() => token.cancel());
    final cache = ref.watch(accountCacheStoreProvider);
    // Start the cache read immediately; the nav request must not wait for it.
    final cachedFuture = cache.load();
    final auth = await ref.watch(authServiceProvider.future);
    final List<Account?> results;
    try {
      results = await Future.wait<Account?>([
        cachedFuture,
        auth.account(cancelToken: token),
      ]);
    } catch (_) {
      if (revision != _revision) return lastAccount;
      rethrow;
    }
    final cached = results[0];
    final account = results[1];
    if (revision != _revision) return lastAccount;
    if (account == null) {
      await cache.clear();
      lastAccount = null;
      return null;
    }
    final merged = cached == null || cached.mid != account.mid
        ? account
        : account.mergedWith(cached);
    lastAccount = merged;
    // Hydrate the signature/statistics in the background; the popover can
    // already render everything the cache knew on its first frame.
    unawaited(_enrich(merged, revision, cache));
    return merged;
  }

  Future<void> _enrich(
    Account base,
    int revision,
    AccountCacheStore cache,
  ) async {
    try {
      final auth = await ref.read(authServiceProvider.future);
      // Both requests are best-effort and independent: nav/stat carries the
      // counts, acc/info carries the signature and senior-member flag.
      final statsFuture = auth.stats().then<AccountStats?>(
        (value) => value,
        onError: (_) => null,
      );
      final infoFuture = ref
          .read(profileServiceProvider.future)
          .then((service) => service.info(base.mid))
          .then<ProfileInfo?>((value) => value, onError: (_) => null);
      final results = await Future.wait<Object?>([statsFuture, infoFuture]);
      if (!ref.mounted || revision != _revision) return;
      final stats = results[0] as AccountStats?;
      final info = results[1] as ProfileInfo?;
      final merged = base.copyWith(
        sign: info != null && info.sign.isNotEmpty ? info.sign : null,
        level: info != null && info.level > 0 ? info.level : null,
        followers: stats?.followers ?? info?.follower,
        followingCount: stats?.following ?? info?.followingCount,
        dynamicCount: stats?.dynamicCount,
        isSeniorMember: info?.isSeniorMember == true ? true : null,
        ipLocation: info?.ipLocation,
      );
      lastAccount = merged;
      await cache.save(merged);
      if (!ref.mounted || revision != _revision) return;
      state = AsyncData(merged);
    } catch (_) {
      // Offline or signed out: keep whatever the cache already provided.
    }
  }

  Future<void> refresh() async {
    if (state.isLoading) return;
    final revision = ++_revision;
    state = const AsyncLoading<Account?>();
    final cache = ref.read(accountCacheStoreProvider);
    try {
      final auth = await ref.read(authServiceProvider.future);
      final account = await auth.account();
      if (ref.mounted && revision == _revision) {
        lastAccount = account;
        state = AsyncData(account);
        if (account != null) unawaited(_enrich(account, revision, cache));
      }
    } catch (error, stack) {
      if (ref.mounted && revision == _revision) {
        state = AsyncError<Account?>(error, stack);
      }
    }
  }

  void authenticated(Account account) {
    _revision++;
    lastAccount = account;
    state = AsyncData(account);
    final cache = ref.read(accountCacheStoreProvider);
    unawaited(cache.save(account));
    unawaited(_enrich(account, _revision, cache));
  }

  void updateCoins(int coins) {
    final account = state.asData?.value;
    if (account == null) return;
    final next = account.copyWith(coins: coins);
    lastAccount = next;
    state = AsyncData(next);
    unawaited(ref.read(accountCacheStoreProvider).save(next));
  }

  void signedOut() {
    _revision++;
    lastAccount = null;
    state = const AsyncData(null);
    unawaited(ref.read(accountCacheStoreProvider).clear());
  }

  Future<void> signOut() async {
    final client = await ref.read(biliClientProvider.future);
    await client.cookies.clearSession();
    signedOut();
  }
}
