import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/auth/auth_service.dart';
import '../core/auth/password_auth_service.dart';
import '../core/network/api_exception.dart';
import '../core/storage/account_cache_store.dart';
import '../core/webview/vip_webview_service.dart';
import '../models/account.dart';
import '../models/profile_info.dart';
import '../models/saved_account.dart';
import 'app_providers.dart';
import 'dynamic_providers.dart';
import 'live_providers.dart';
import 'profile_provider.dart';
import 'storage_provider.dart';

final authServiceProvider = FutureProvider<AuthService>(
  (ref) async => AuthService(await ref.watch(biliClientProvider.future)),
);

final passwordAuthServiceProvider =
    FutureProvider.autoDispose<PasswordAuthService>((ref) async {
      final client = await ref.watch(biliClientProvider.future);
      final window = ref.read(desktopWindowProvider);
      final service = PasswordAuthService(
        client,
        onBringAppToFront: window.bringToFront,
      );
      ref.onDispose(service.dispose);
      return service;
    });

final savedAccountsProvider =
    AsyncNotifierProvider<SavedAccountsController, List<SavedAccountRecord>>(
      SavedAccountsController.new,
    );

class SavedAccountsController extends AsyncNotifier<List<SavedAccountRecord>> {
  @override
  Future<List<SavedAccountRecord>> build() async {
    try {
      final index = await ref.watch(accountVaultStoreProvider).loadIndex();
      return index.accounts;
    } catch (_) {
      return const [];
    }
  }

  void setRecords(List<SavedAccountRecord> records) {
    if (!ref.mounted) return;
    state = AsyncData(List<SavedAccountRecord>.unmodifiable(records));
  }

  Future<void> reload() async {
    try {
      final index = await ref.read(accountVaultStoreProvider).loadIndex();
      if (!ref.mounted) return;
      state = AsyncData(index.accounts);
    } catch (_) {
      // Keep the last rendered list when the index cannot be read.
    }
  }
}

final accountProvider = AsyncNotifierProvider<AccountController, Account?>(
  AccountController.new,
);

class AccountController extends AsyncNotifier<Account?> {
  int _revision = 0;
  int _switchOpId = 0;
  Future<void> _opQueue = Future<void>.value();
  Future<void> _persistQueue = Future<void>.value();
  Account? lastAccount;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _opQueue.catchError((Object _) {}).then((_) => action());
    _opQueue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _serializedPersist(Future<void> Function() action) {
    final next = _persistQueue.catchError((Object _) {}).then((_) => action());
    _persistQueue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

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
      unawaited(_safeSetActiveMid(null));
      lastAccount = null;
      return null;
    }
    final merged = cached == null || cached.mid != account.mid
        ? account
        : account.mergedWith(cached);
    lastAccount = merged;
    unawaited(_persistRecord(merged, auth: auth, snapshotCookies: true, setActive: true));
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
      unawaited(_persistRecord(merged, auth: auth, snapshotCookies: false));
    } catch (_) {
      // Offline or signed out: keep whatever the cache already provided.
    }
  }

  Future<void> _safeSetActiveMid(int? mid) async {
    try {
      await ref.read(accountVaultStoreProvider).setActiveMid(mid);
    } catch (_) {
      // Index updates are best-effort and must not block auth startup.
    }
  }

  Future<void> _persistRecord(
    Account account, {
    required AuthService auth,
    required bool snapshotCookies,
    bool setActive = false,
    bool? sessionExpired,
  }) => _serializedPersist(() async {
    try {
      final vault = ref.read(accountVaultStoreProvider);
      bool? hasSession;
      if (snapshotCookies && vault.isVaultSupported) {
        final snapshot = await auth.client.cookies.snapshotSession();
        final mid = snapshot.sessionMid;
        if (snapshot.isValid && (mid == null || mid == account.mid)) {
          final saved = await vault.saveSession(account.mid, snapshot);
          if (saved) hasSession = true;
        }
      }
      if (!ref.mounted) return;
      final index = await vault.upsertRecord(
        account,
        hasSession: hasSession,
        sessionExpired: hasSession == true ? false : sessionExpired,
        setActive: setActive,
      );
      if (!ref.mounted) return;
      ref.read(savedAccountsProvider.notifier).setRecords(index.accounts);
    } catch (error) {
      debugPrint('[account-vault] persist failed mid=${account.mid}: $error');
    }
  });

  Future<void> _clearWebviewSessionSafely() async {
    try {
      await VipWebviewService.clearIfInitialized();
    } catch (error) {
      debugPrint('[account] clear webview session failed: $error');
    }
  }

  void _invalidateAccountScopedProviders({
    int? previousMid,
    int? nextMid,
  }) {
    if (!ref.mounted) return;
    ref.invalidate(dynamicFeedProvider);
    ref.invalidate(followedLiveProvider);
    if (previousMid != null && previousMid > 0) {
      ref.invalidate(profileInfoProvider(previousMid));
    }
    if (nextMid != null && nextMid > 0 && nextMid != previousMid) {
      ref.invalidate(profileInfoProvider(nextMid));
    }
  }

  /// Captures the currently signed-in account's latest cookies into the DPAPI
  /// vault before opening a login dialog that will overwrite the active jar.
  Future<void> snapshotCurrentAccount() async {
    final current = state.asData?.value ?? lastAccount;
    if (current == null || current.mid <= 0) return;
    try {
      final auth = await ref.read(authServiceProvider.future);
      await _persistRecord(
        current,
        auth: auth,
        snapshotCookies: true,
        setActive: true,
      );
    } catch (_) {
      // Best-effort snapshot before adding another account.
    }
  }

  bool _refreshing = false;

  Future<void> refresh() async {
    if (state.isLoading || _refreshing) return;
    _refreshing = true;
    final revision = ++_revision;
    if (!state.hasValue) {
      state = const AsyncLoading<Account?>();
    }
    final cache = ref.read(accountCacheStoreProvider);
    try {
      final auth = await ref.read(authServiceProvider.future);
      final account = await auth.account();
      if (ref.mounted && revision == _revision) {
        lastAccount = account;
        state = AsyncData(account);
        if (account != null) {
          unawaited(
            _persistRecord(
              account,
              auth: auth,
              snapshotCookies: true,
              setActive: true,
            ),
          );
          unawaited(_enrich(account, revision, cache));
        } else {
          await cache.clear();
          unawaited(_safeSetActiveMid(null));
        }
      }
    } catch (error, stack) {
      if (ref.mounted && revision == _revision) {
        state = AsyncError<Account?>(error, stack);
      }
    } finally {
      _refreshing = false;
    }
  }

  void authenticated(Account account) {
    final previousMid = state.asData?.value?.mid ?? lastAccount?.mid;
    _revision++;
    final opId = ++_switchOpId;
    lastAccount = account;
    state = AsyncData(account);
    final cache = ref.read(accountCacheStoreProvider);
    unawaited(cache.save(account));
    if (previousMid != account.mid) {
      unawaited(_clearWebviewSessionSafely());
      _invalidateAccountScopedProviders(
        previousMid: previousMid,
        nextMid: account.mid,
      );
    }
    unawaited(
      _serialized(() async {
        if (!ref.mounted || opId != _switchOpId) return;
        try {
          final auth = await ref.read(authServiceProvider.future);
          if (!ref.mounted || opId != _switchOpId) return;
          await _persistRecord(
            account,
            auth: auth,
            snapshotCookies: true,
            setActive: true,
            sessionExpired: false,
          );
        } catch (_) {
          // Persistence errors must not break an active login.
        }
      }),
    );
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

  /// Validates and switches to a previously recorded account without tearing
  /// down the active session if verification fails or the target expired.
  Future<AccountSwitchResult> switchAccount(int targetMid) =>
      _serialized(() async {
        if (targetMid <= 0) {
          return const AccountSwitchResult(
            AccountSwitchStatus.missingSession,
            message: '无效的账号记录',
          );
        }
        final current = state.asData?.value;
        if (current != null && current.mid == targetMid) {
          return AccountSwitchResult(
            AccountSwitchStatus.alreadyActive,
            account: current,
          );
        }
        final opId = ++_switchOpId;
        final vault = ref.read(accountVaultStoreProvider);
        if (!vault.isVaultSupported) {
          return const AccountSwitchResult(
            AccountSwitchStatus.vaultUnavailable,
            message: '当前平台不支持加密多账号切换',
          );
        }
        final AuthService auth;
        try {
          auth = await ref.read(authServiceProvider.future);
        } catch (_) {
          return const AccountSwitchResult(
            AccountSwitchStatus.networkError,
            message: '网络服务尚未就绪，请重试',
          );
        }
        if (current != null && current.mid != targetMid) {
          await _persistRecord(
            current,
            auth: auth,
            snapshotCookies: true,
            setActive: true,
          );
        }
        final snapshot = await vault.readSession(targetMid);
        if (snapshot == null || !snapshot.isValid) {
          final index = await vault.markSessionExpired(targetMid, true);
          if (ref.mounted) {
            ref.read(savedAccountsProvider.notifier).setRecords(index.accounts);
          }
          return const AccountSwitchResult(
            AccountSwitchStatus.missingSession,
            message: '该账号本地登录凭证已失效，请重新登录',
          );
        }
        final Account verified;
        try {
          verified = await auth.verifyCookies(snapshot.toCookies());
        } on BiliApiException catch (error) {
          if (error.code == -101) {
            final index = await vault.markSessionExpired(targetMid, true);
            if (ref.mounted) {
              ref
                  .read(savedAccountsProvider.notifier)
                  .setRecords(index.accounts);
            }
            return const AccountSwitchResult(
              AccountSwitchStatus.expired,
              message: '该账号登录已过期，请重新登录',
            );
          }
          return AccountSwitchResult(
            AccountSwitchStatus.networkError,
            message: '切换账号失败：${error.message}',
          );
        } catch (_) {
          return const AccountSwitchResult(
            AccountSwitchStatus.networkError,
            message: '切换账号失败，请检查网络后重试',
          );
        }
        if (!ref.mounted || opId != _switchOpId) {
          return const AccountSwitchResult(AccountSwitchStatus.cancelled);
        }
        final previousMid = state.asData?.value?.mid ?? lastAccount?.mid;
        final cachedRecord = (await vault.loadIndex()).findByMid(verified.mid);
        final merged = cachedRecord == null
            ? verified
            : verified.mergedWith(cachedRecord.account);
        _revision++;
        final revision = _revision;
        await auth.client.cookies.replaceSession(
          snapshot.toCookies(),
          refreshToken: snapshot.refreshToken,
        );
        await _clearWebviewSessionSafely();
        if (!ref.mounted || opId != _switchOpId) {
          return const AccountSwitchResult(AccountSwitchStatus.cancelled);
        }
        lastAccount = merged;
        state = AsyncData(merged);
        final cache = ref.read(accountCacheStoreProvider);
        await cache.save(merged);
        final index = await vault.upsertRecord(
          merged,
          hasSession: true,
          sessionExpired: false,
          setActive: true,
        );
        if (!ref.mounted) {
          return AccountSwitchResult(
            AccountSwitchStatus.switched,
            account: merged,
          );
        }
        ref.read(savedAccountsProvider.notifier).setRecords(index.accounts);
        _invalidateAccountScopedProviders(
          previousMid: previousMid,
          nextMid: merged.mid,
        );
        unawaited(_enrich(merged, revision, cache));
        return AccountSwitchResult(
          AccountSwitchStatus.switched,
          account: merged,
        );
      });

  /// Deletes the local encrypted credential and index entry for [mid].
  /// Signs out if [mid] is currently active.
  Future<void> removeSavedAccount(int mid) => _serialized(() async {
    // Wait for any queued persist so it cannot resurrect the removed account.
    await _persistQueue.catchError((Object _) {});
    final vault = ref.read(accountVaultStoreProvider);
    final activeMid = state.asData?.value?.mid ?? lastAccount?.mid;
    final index = await vault.removeAccount(mid);
    if (ref.mounted) {
      ref.read(savedAccountsProvider.notifier).setRecords(index.accounts);
    }
    if (activeMid == mid) {
      final auth = await ref.read(authServiceProvider.future);
      await _clearWebviewSessionSafely();
      await auth.client.cookies.clearSession();
      signedOut();
    }
  });

  void signedOut() {
    final previousMid = state.asData?.value?.mid ?? lastAccount?.mid;
    _revision++;
    _switchOpId++;
    lastAccount = null;
    state = const AsyncData(null);
    unawaited(ref.read(accountCacheStoreProvider).clear());
    _invalidateAccountScopedProviders(previousMid: previousMid, nextMid: null);
  }

  /// Signs out the active session while keeping saved accounts in the encrypted
  /// vault so the user can switch back with one click from `/vip`.
  Future<void> signOut() => _serialized(() async {
    final current = state.asData?.value ?? lastAccount;
    final auth = await ref.read(authServiceProvider.future);
    if (current != null && current.mid > 0) {
      await _persistRecord(
        current,
        auth: auth,
        snapshotCookies: true,
        setActive: false,
      );
    }
    await _clearWebviewSessionSafely();
    await auth.client.cookies.clearSession();
    await _safeSetActiveMid(null);
    signedOut();
  });
}
