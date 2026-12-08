import 'package:bilipure/core/content/profile_settings_service.dart';
import 'package:bilipure/core/storage/profile_preferences_store.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/profile_preferences.dart';
import 'package:bilipure/models/profile_privacy.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_preferences_provider.dart';
import 'package:bilipure/ui/pages/profile/profile_preferences_sheet.dart';
import 'package:bilipure/ui/widgets/bili_switch.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _info = ProfileInfo(
  mid: 2,
  name: '测试用户',
  face: '',
  sign: '旧签名',
  level: 4,
  isVip: false,
  vipLabel: '未开通大会员',
  following: false,
  followingCount: 12,
  follower: 25,
  likeCount: 100,
  archiveCount: 3,
);

class _SignedInAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 2,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _MemoryPreferencesStore extends ProfilePreferencesStore {
  ProfilePreferences value = const ProfilePreferences();

  @override
  Future<ProfilePreferences> load() async => value;

  @override
  Future<void> save(ProfilePreferences preferences) async {
    value = preferences;
  }
}

class _FakeSettingsService implements ProfileSettingsService {
  _FakeSettingsService({Completer<void>? privacyGate})
    : privacyDelay = privacyGate;

  bool failPrivacy = false;
  bool failHistory = false;
  final Completer<void>? privacyDelay;
  /// Lets a test hold a privacy write in flight to observe the optimistic UI.
  Completer<void>? privacyWriteGate;
  /// Same, for the history-shadow write.
  Completer<void>? historyWriteGate;
  String? lastSign;
  final privacyCalls = <String>[];

  @override
  Future<ProfilePrivacySettings> privacy({dynamic cancelToken}) async {
    final delay = privacyDelay;
    if (delay != null) await delay.future;
    return const ProfilePrivacySettings({
      'fav_video': true,
      'bangumi': false,
      'groups': true,
      'likes_video': false,
      'coins_video': true,
      'played_game': false,
    });
  }

  @override
  Future<void> updatePrivacy({
    required ProfilePrivacyField field,
    required bool value,
    dynamic cancelToken,
  }) async {
    privacyCalls.add('${field.field}=$value');
    final gate = privacyWriteGate;
    if (gate != null) await gate.future;
    if (failPrivacy && field == ProfilePrivacyField.favVideo) {
      throw StateError('隐私修改失败');
    }
  }

  @override
  Future<bool> historyShadow({dynamic cancelToken}) async => false;

  @override
  Future<void> setHistoryShadow(bool value, {dynamic cancelToken}) async {
    final gate = historyWriteGate;
    if (gate != null) await gate.future;
    if (failHistory) throw StateError('观看历史修改失败');
  }

  @override
  Future<void> updateSignature(String sign, {dynamic cancelToken}) async {
    lastSign = sign;
  }
}

class _Host extends ConsumerWidget {
  const _Host({required this.onSignatureSaved});

  final ValueChanged<String> onSignatureSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(profilePreferencesProvider);
    return Scaffold(
      body: Column(
        children: [
          Text('uid:${prefs.showUid}'),
          Text('default:${prefs.defaultTab}'),
          TextButton(
            onPressed: () => showProfilePreferencesSheet(
              context,
              info: _info,
              initialSign: '旧签名',
              onSignatureSaved: onSignatureSaved,
            ),
            child: const Text('open'),
          ),
        ],
      ),
    );
  }
}

Future<_FakeSettingsService> _pumpHost(
  WidgetTester tester, {
  required _MemoryPreferencesStore store,
  required ValueChanged<String> onSignatureSaved,
  Completer<void>? privacyGate,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fake = _FakeSettingsService(privacyGate: privacyGate);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountProvider.overrideWith(_SignedInAccount.new),
        profileSettingsServiceProvider.overrideWith((ref) async => fake),
        profilePreferencesStoreProvider.overrideWithValue(store),
        initialProfilePreferencesProvider.overrideWithValue(
          const ProfilePreferences(),
        ),
      ],
      child: MaterialApp(
        home: _Host(onSignatureSaved: onSignatureSaved),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return fake;
}

void main() {
  testWidgets('local preferences apply immediately and signature saves', (
    tester,
  ) async {
    String? savedSign;
    final store = _MemoryPreferencesStore();
    final fake = await _pumpHost(
      tester,
      store: store,
      onSignatureSaved: (value) => savedSign = value,
    );
    expect(find.text('个人主页偏好'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('关闭'), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('profile-prefs-close-btn'))),
      const Size(30, 30),
    );
    expect(
      tester.getSize(find.byKey(const Key('profile-sign-save'))).height,
      32,
    );

    final uidSwitch = find.descendant(
      of: find.byKey(const Key('profile-pref-uid')),
      matching: find.byType(BiliSwitch),
    );
    await tester.ensureVisible(uidSwitch);
    await tester.tap(uidSwitch);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('uid:false'), findsOneWidget);
    expect(store.value.showUid, isFalse);

    await tester.ensureVisible(find.text('追番'));
    await tester.tap(find.text('追番'));
    await tester.pump(const Duration(milliseconds: 280));
    expect(find.text('default:3'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('profile-sign-field')));
    await tester.enterText(
      find.byKey(const Key('profile-sign-field')),
      '新签名',
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('profile-sign-save')));
    await tester.tap(find.byKey(const Key('profile-sign-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(fake.lastSign, '新签名');
    expect(savedSign, '新签名');
    expect(tester.takeException(), isNull);
  });

  testWidgets('privacy toggle rolls back on failure', (tester) async {
    final store = _MemoryPreferencesStore();
    final fake = await _pumpHost(
      tester,
      store: store,
      onSignatureSaved: (_) {},
    );
    fake.failPrivacy = true;
    final row = find.byKey(const Key('profile-privacy-fav_video'));
    await tester.ensureVisible(row);
    final toggle = find.descendant(
      of: row,
      matching: find.byType(BiliSwitch),
    );
    // The session privacy provider resolves through several async hops
    // (network -> service -> privacy); pump until the real value arrives so
    // the test clicks the loaded switch, not the pre-load placeholder.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<BiliSwitch>(toggle).value, isTrue);
    // Hold the write so the optimistic state is observable before it settles.
    final gate = fake.privacyWriteGate = Completer<void>();
    await tester.tap(toggle);
    await tester.pump();
    // Optimistic update: the switch stays mounted at the tapped value while
    // the request is in flight (no spinner swap).
    expect(tester.widget<BiliSwitch>(toggle).value, isFalse);
    expect(find.byType(PiliLoader), findsNothing);
    gate.complete();
    await tester.pump(const Duration(milliseconds: 500));
    // Request failed: the switch rolls back to the server value.
    expect(tester.widget<BiliSwitch>(toggle).value, isTrue);
    expect(fake.privacyCalls, contains('fav_video=false'));
    expect(find.text('隐私修改失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history shadow toggle rolls back on failure', (tester) async {
    final store = _MemoryPreferencesStore();
    final fake = await _pumpHost(
      tester,
      store: store,
      onSignatureSaved: (_) {},
    );
    fake.failHistory = true;
    final row = find.byKey(const Key('profile-history-shadow'));
    await tester.ensureVisible(row);
    final toggle = find.descendant(
      of: row,
      matching: find.byType(BiliSwitch),
    );
    // The history row renders a real switch even before/while its value
    // loads, so the row never shifts between spinner and switch.
    expect(tester.widget<BiliSwitch>(toggle).value, isFalse);
    final gate = fake.historyWriteGate = Completer<void>();
    await tester.tap(toggle);
    await tester.pump();
    // Optimistic: stays at the tapped value while the request is in flight.
    expect(tester.widget<BiliSwitch>(toggle).value, isTrue);
    gate.complete();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<BiliSwitch>(toggle).value, isFalse);
    expect(find.text('观看历史修改失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('privacy switches render dimmed before first load', (
    tester,
  ) async {
    final store = _MemoryPreferencesStore();
    // The privacy fetch never completes during this test, so the sheet keeps
    // its pre-load state.
    final fake = await _pumpHost(
      tester,
      store: store,
      onSignatureSaved: (_) {},
      privacyGate: Completer<void>(),
    );
    final row = find.byKey(const Key('profile-privacy-fav_video'));
    final toggle = find.descendant(
      of: row,
      matching: find.byType(BiliSwitch),
    );
    // The switch exists (stable row height) but is disabled and dimmed; the
    // section title shows the 14x14 spinner instead of a fake all-off state.
    expect(tester.widget<BiliSwitch>(toggle), isNotNull);
    final ignore = find.ancestor(
      of: toggle.first,
      matching: find.byType(IgnorePointer),
    );
    expect(tester.widget<IgnorePointer>(ignore.first).ignoring, isTrue);
    expect(find.byType(PiliLoader), findsWidgets);
    expect(fake.privacyCalls, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
