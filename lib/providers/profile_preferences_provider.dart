import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/profile_settings_service.dart';
import '../core/storage/profile_preferences_store.dart';
import '../models/profile_preferences.dart';
import '../models/profile_privacy.dart';
import 'account_provider.dart';
import 'app_providers.dart';
import 'app_settings_provider.dart';

final profilePreferencesStoreProvider = Provider<ProfilePreferencesStore>(
  (ref) => ProfilePreferencesStore(),
);

final initialProfilePreferencesProvider = Provider<ProfilePreferences>(
  (ref) => const ProfilePreferences(),
);

final profilePreferencesProvider =
    NotifierProvider<ProfilePreferencesController, ProfilePreferences>(
      ProfilePreferencesController.new,
    );

class ProfilePreferencesController extends Notifier<ProfilePreferences> {
  Future<void> _saveQueue = Future.value();
  int _revision = 0;

  @override
  ProfilePreferences build() => ref.read(initialProfilePreferencesProvider);

  Future<void> _commit(ProfilePreferences next) {
    state = next;
    final snapshot = next;
    final revision = ++_revision;
    _saveQueue = _saveQueue
        .catchError((Object _) {})
        .then((_) async {
          if (!ref.mounted || revision < _revision) return;
          await ref.read(profilePreferencesStoreProvider).save(snapshot);
          if (ref.mounted) {
            ref.read(settingsSaveErrorProvider.notifier).set(null);
          }
        })
        .catchError((Object error) {
          if (ref.mounted) {
            ref
                .read(settingsSaveErrorProvider.notifier)
                .set('个人主页偏好保存失败：$error');
          }
        });
    return _saveQueue;
  }

  /// Waits for queued local preference writes; used before installer handoff.
  Future<void> flush() => _saveQueue;

  Future<void> setDefaultTab(int value) {
    if (state.defaultTab == value.clamp(0, 3)) return Future.value();
    return _commit(state.copyWith(defaultTab: value));
  }

  Future<void> setShowUid(bool value) {
    if (state.showUid == value) return Future.value();
    return _commit(state.copyWith(showUid: value));
  }

  Future<void> setShowIp(bool value) {
    if (state.showIp == value) return Future.value();
    return _commit(state.copyWith(showIp: value));
  }

  Future<void> setShowStats(bool value) {
    if (state.showStats == value) return Future.value();
    return _commit(state.copyWith(showStats: value));
  }

  Future<void> setHeaderStyle(ProfileHeaderStyle value) {
    if (state.headerStyle == value) return Future.value();
    return _commit(state.copyWith(headerStyle: value));
  }

  Future<void> setDensity(ProfileGridDensity value) {
    if (state.density == value) return Future.value();
    return _commit(state.copyWith(density: value));
  }
}

final profileSettingsServiceProvider = FutureProvider<ProfileSettingsService>(
  (ref) async {
    final client = await ref.watch(networkProvider.future);
    return BiliProfileSettingsService(client);
  },
);

/// Session-scoped privacy snapshot. The preferences sheet reads this first so
/// reopening the dialog does not flash an unloaded state; it is invalidated on
/// a successful write (the sheet owns optimistic updates and rollback). It
/// also waits for the account state so the first evaluation never runs while
/// the sign-in status is still loading (that would cache an error instead of
/// the real values).
final profilePrivacyProvider = FutureProvider<ProfilePrivacySettings>((ref) async {
  final account = await ref.watch(accountProvider.future);
  final service = await ref.watch(profileSettingsServiceProvider.future);
  if (account == null) {
    throw StateError('请先登录后再操作');
  }
  return service.privacy();
});

final historyShadowProvider = FutureProvider.autoDispose<bool>((ref) async {
  final service = await ref.watch(profileSettingsServiceProvider.future);
  return service.historyShadow();
});
