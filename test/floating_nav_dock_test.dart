import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/providers/account_anchor_provider.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/ui/shell/floating_nav_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('floating nav items share the dock center line', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWith(_AnonymousAccount.new)],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 68,
                height: 640,
                child: FloatingNavDock(location: '/', onNavigate: _ignore),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dockCenter = tester
        .getCenter(find.byKey(const Key('desktop-navigation')))
        .dx;
    for (final label in ['首页', '动态', '直播', '设置', '账号']) {
      final center = tester.getCenter(find.text(label)).dx;
      expect(center, closeTo(dockCenter, 1.0), reason: label);
    }
  });

  testWidgets(
    'account card starts at the nav right edge and shares its bottom',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWith(_SignedInAccount.new),
            profileInfoProvider.overrideWith(
              (ref, mid) async => ProfileInfo(
                mid: mid,
                name: '测试账号',
                face: '',
                sign: '',
                level: 6,
                isVip: false,
                vipLabel: '未开通大会员',
                following: false,
                followingCount: 12,
                follower: 34,
                likeCount: 0,
                archiveCount: 0,
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 68,
                  height: 640,
                  child: FloatingNavDock(location: '/', onNavigate: _ignore),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final nav = tester.getRect(find.byKey(const Key('desktop-navigation')));
      await tester.tap(find.byKey(const Key('navigation-account')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final card = tester.getRect(find.byKey(const Key('account-popover')));
      expect(card.left, closeTo(nav.right + 8, 0.5));
      expect(card.bottom, closeTo(nav.bottom, 0.5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('side rail avatar follows only the sideRail anchor', (
    tester,
  ) async {
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWith(_SignedInAccount.new)],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 68,
                height: 640,
                child: Consumer(
                  builder: (context, r, _) {
                    ref = r;
                    return const FloatingNavDock(
                      location: '/vip',
                      onNavigate: _ignore,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    AnimatedOpacity ring() => tester.widget<AnimatedOpacity>(
      find.byKey(const Key('morphing-avatar-ring')),
    );
    expect(ring().opacity, 0);

    ref.read(accountAnchorProvider.notifier).select(AccountAnchor.topBar);
    await tester.pumpAndSettle();
    expect(ring().opacity, 0);

    ref.read(accountAnchorProvider.notifier).select(AccountAnchor.sideRail);
    await tester.pumpAndSettle();
    expect(ring().opacity, 1);

    ref.read(accountAnchorProvider.notifier).clear();
    await tester.pumpAndSettle();
    expect(ring().opacity, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark rail surface, right divider and bottom safe gap', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWith(_AnonymousAccount.new)],
        child: MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 68,
                height: 640,
                child: FloatingNavDock(location: '/', onNavigate: _ignore),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final theme = AppTheme.build(Brightness.dark);
    final surface = tester.widget<Container>(
      find.byKey(const Key('nav-rail-surface')),
    );
    expect(
      (surface.decoration! as BoxDecoration).color,
      theme.colorScheme.surfaceContainerLow.withValues(
        alpha: AppTheme.darkSurfaceGlowOpacity,
      ),
    );

    final dividerFinder = find.byKey(const Key('nav-rail-divider'));
    final divider = tester.widget<Container>(dividerFinder);
    expect(divider.color, Colors.white.withValues(alpha: 0.09));
    final dividerRect = tester.getRect(dividerFinder);
    final dockRect = tester.getRect(
      find.byKey(const Key('desktop-navigation')),
    );
    expect(dividerRect.width, 1);
    expect(dividerRect.right, closeTo(dockRect.right, 0.01));
    expect(dividerRect.top, closeTo(dockRect.top, 0.01));
    expect(dividerRect.bottom, closeTo(dockRect.bottom, 0.01));

    final accountRect = tester.getRect(find.text('账号'));
    expect(dockRect.bottom - accountRect.bottom, inInclusiveRange(12, 16));
  });
}

void _ignore(String _) {}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

class _SignedInAccount extends AccountController {
  @override
  Future<Account> build() async => const Account(
    mid: 42,
    name: '测试账号',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}
