import 'dart:async';

import 'package:bilipure/core/content/vip_privilege_service.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/vip_privilege.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/providers/vip_provider.dart';
import 'package:bilipure/ui/widgets/account_popover.dart';
import 'package:bilipure/ui/widgets/bili_level_badge.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _account = Account(
  mid: 444654365,
  name: '稀史莱姆',
  avatarUrl: '',
  vip: VipInfo(
    type: 2,
    status: 1,
    labelText: '年度大会员',
    labelTheme: 'annual_vip',
  ),
  coins: 18,
  bcoin: 0,
  level: 6,
  followers: 543,
  followingCount: 25,
  sign: '这是缓存里的个性签名，第一帧就应该出现',
  isSeniorMember: true,
);

class _FakeVipService implements VipPrivilegeService {
  @override
  Future<VipPrivilegeSnapshot> status({CancelToken? cancelToken}) async =>
      const VipPrivilegeSnapshot(
        isVip: true,
        entries: [VipPrivilege(type: 1, state: 0)],
      );

  @override
  Future<void> receive(int type, {CancelToken? cancelToken}) async {}

  @override
  Future<void> receiveBcoin({CancelToken? cancelToken}) async {}
}

void main() {
  testWidgets('popover locks 376 width and renders cached data on frame one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Never resolves: the UI must be complete from the account cache alone.
    final pending = Completer<ProfileInfo>();
    addTearDown(() => pending.completeError(StateError('cancelled')));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileInfoProvider(444654365).overrideWith((ref) => pending.future),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showAccountPopover(context, ref, _account),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final card = find.byKey(const Key('account-popover'));
    expect(card, findsOneWidget);
    expect(tester.getSize(card).width, 376);
    expect(find.text('稀史莱姆'), findsOneWidget);
    expect(find.text('年度大会员'), findsOneWidget);
    expect(find.text(_account.sign), findsOneWidget);
    expect(find.text('543'), findsOneWidget);
    expect(find.text('25'), findsOneWidget);
    // LV6 + 硬核会员 share the official badge.
    expect(find.byType(BiliLevelBadge), findsOneWidget);
    expect(find.byTooltip('硬核会员 LV6'), findsOneWidget);

    final container = tester.widget<Container>(card);
    final decoration = container.decoration as BoxDecoration;
    expect(decoration.color!.a, 1);

    final signRect = tester.getRect(find.text(_account.sign));
    expect(signRect.height, lessThanOrEqualTo(18));
    final cs = Theme.of(tester.element(card)).colorScheme;
    expect(
      tester.getSize(find.byKey(const Key('account-vip-pill'))).width,
      lessThan(100),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    final coinsFinder = find.byKey(const Key('account-stat-coins'));
    BoxDecoration cellDecoration(Finder finder) {
      final animated = find.descendant(
        of: finder,
        matching: find.byType(AnimatedContainer),
      );
      if (animated.evaluate().isNotEmpty) {
        return tester.widget<AnimatedContainer>(animated).decoration!
            as BoxDecoration;
      }
      return tester
              .widget<Container>(
                find.descendant(of: finder, matching: find.byType(Container)),
              )
              .decoration!
          as BoxDecoration;
    }

    final coinsBefore = cellDecoration(coinsFinder).color;
    await mouse.moveTo(tester.getCenter(coinsFinder));
    await tester.pumpAndSettle();
    expect(cellDecoration(coinsFinder).color, coinsBefore);

    final followerFinder = find.byKey(const Key('account-stat-follower'));
    await mouse.moveTo(tester.getCenter(followerFinder));
    await tester.pumpAndSettle();
    final followerDecoration = cellDecoration(followerFinder);
    final followerRadius =
        followerDecoration.borderRadius! as BorderRadius;
    expect(
      followerDecoration.color,
      Color.alphaBlend(
        cs.onSurface.withValues(alpha: 0.07),
        cs.surfaceContainerHigh,
      ),
    );
    expect(followerRadius.topLeft.x, 8);
    expect(followerRadius.topRight.x, 18);

    await mouse.moveTo(
      tester.getCenter(find.byKey(const Key('account-popover-logout'))),
    );
    await tester.pumpAndSettle();
    final logoutDecoration = tester
            .widget<AnimatedContainer>(
              find.byKey(const Key('account-popover-logout')),
            )
            .decoration!
        as BoxDecoration;
    final logoutRadius = logoutDecoration.borderRadius! as BorderRadius;
    expect(
      logoutDecoration.color,
      Color.alphaBlend(
        cs.error.withValues(alpha: 0.14),
        cs.surfaceContainerHigh,
      ),
    );
    expect(logoutRadius.topLeft.x, 8);
    expect(logoutRadius.topRight.x, 19);

    await tester.tap(find.byTooltip('关闭账号资料卡'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty sign keeps the popover compact', (
    tester,
  ) async {
    const empty = Account(
      mid: 1,
      name: '无签名用户',
      avatarUrl: '',
      vip: VipInfo(type: 0, status: 0),
      level: 0,
    );
    final pending = Completer<ProfileInfo>();
    addTearDown(() => pending.completeError(StateError('cancelled')));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileInfoProvider(1).overrideWith((ref) => pending.future),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showAccountPopover(context, ref, empty),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('这个人很懒，什么都没有写'), findsNothing);
    expect(find.text('未开通'), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('account-popover'))).width, 376);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark hover uses the dark neutral wash', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pending = Completer<ProfileInfo>();
    addTearDown(() => pending.completeError(StateError('cancelled')));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileInfoProvider(_account.mid).overrideWith((ref) => pending.future),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showAccountPopover(context, ref, _account),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(find.byKey(const Key('account-stat-follower'))),
    );
    await tester.pumpAndSettle();
    final cs = Theme.of(
      tester.element(find.byKey(const Key('account-popover'))),
    ).colorScheme;
    final decoration = tester
            .widget<AnimatedContainer>(
              find.descendant(
                of: find.byKey(const Key('account-stat-follower')),
                matching: find.byType(AnimatedContainer),
              ),
            )
            .decoration!
        as BoxDecoration;
    expect(
      decoration.color,
      Color.alphaBlend(
        cs.onSurface.withValues(alpha: 0.08),
        cs.surfaceContainerHigh,
      ),
    );
    expect((decoration.borderRadius! as BorderRadius).topLeft.x, 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets('membership action opens the benefits dialog', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pending = Completer<ProfileInfo>();
    addTearDown(() => pending.completeError(StateError('cancelled')));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileInfoProvider(_account.mid).overrideWith((ref) => pending.future),
          vipPrivilegeServiceProvider.overrideWith(
            (ref) async => _FakeVipService(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showAccountPopover(context, ref, _account),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('account-popover')), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-popover-vip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('vip-benefits-dialog')), findsOneWidget);
    expect(find.text('年度大会员'), findsOneWidget);

    await tester.tap(find.byKey(const Key('vip-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vip-benefits-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
