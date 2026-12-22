import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/download/download_store.dart';
import 'package:bilipure/core/history/history_store.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/download_provider.dart';
import 'package:bilipure/providers/history_provider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real profile card, local history and honest stage 7 states', (
    tester,
  ) async {
    final desktop = DesktopWindow.initialize();
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    final tempBase = Directory(
      '${Directory.current.path}${Platform.pathSeparator}build'
      '${Platform.pathSeparator}stage7-temp',
    );
    await tempBase.create(recursive: true);
    final tempRoot = await tempBase.createTemp('run-');
    addTearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });
    final historyDirectory = Directory('${tempRoot.path}/history')
      ..createSync(recursive: true);
    final downloadDirectory = Directory('${tempRoot.path}/downloads')
      ..createSync(recursive: true);
    final settingsDirectory = Directory('${tempRoot.path}/settings')
      ..createSync(recursive: true);
    final key = GlobalKey();
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        biliClientProvider.overrideWith((ref) async => client),
        accountProvider.overrideWith(_AnonymousAccount.new),
        settingsStoreProvider.overrideWithValue(
          SettingsStore(directory: settingsDirectory),
        ),
        historyStoreProvider.overrideWithValue(
          HistoryStore(directory: historyDirectory),
        ),
        downloadStoreProvider.overrideWithValue(
          DownloadStore(directory: downloadDirectory),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(client.close);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(key: key, child: const BiliPureApp()),
      ),
    );
    desktop.show();
    await tester.pumpAndSettle();

    Future<void> waitFor(bool Function() condition, String label) async {
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          stdout.writeln('timeout texts: ${_visibleTexts(tester)}');
          final error = tester.takeException();
          if (error != null) stdout.writeln('test exception: $error');
          throw StateError('等待超时：$label');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> capture(String name) async {
      const captureDir = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
      if (captureDir.isEmpty) return;
      await Directory(captureDir).create(recursive: true);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$captureDir/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }

    final routerContext = tester.element(
      find.byKey(const Key('global-search')),
    );
    final router = GoRouter.of(routerContext);

    await container.read(historyProvider.future);
    await container
        .read(historyProvider.notifier)
        .record(
          bvid: 'BV1GJ411x7h7',
          aid: 1,
          title: '本地历史验证视频',
          coverUrl: '',
          ownerName: 'PiliPala',
          duration: const Duration(minutes: 3),
          position: const Duration(minutes: 1),
          qualityLabel: '1080P',
        );
    router.go('/history');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('history-page')), findsOneWidget);
    expect(find.text('本地历史验证视频'), findsOneWidget);
    expect(find.byKey(const Key('history-list')), findsOneWidget);
    await capture('stage7-history');

    router.go('/watch-later');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('watch-later-page')), findsNothing);
    expect(find.text('登录后使用稍后再看'), findsOneWidget);
    await capture('stage7-watch-later-anonymous');

    router.go('/profile?mid=2');
    await waitFor(
      () =>
          find.byKey(const Key('profile-page')).evaluate().isNotEmpty ||
          find.text('个人空间加载失败').evaluate().isNotEmpty,
      '个人空间接口',
    );
    final profileLoaded = find
        .byKey(const Key('profile-page'))
        .evaluate()
        .isNotEmpty;
    if (profileLoaded) {
      expect(find.text('投稿视频'), findsWidgets);
      expect(find.text('动态'), findsWidgets);
      expect(find.text('收藏夹'), findsOneWidget);
      expect(find.text('追番'), findsOneWidget);
      await capture('stage7-profile');
      await tester.tap(find.byKey(const Key('profile-tab-1')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);
      await capture('stage7-profile-dynamics');
      await tester.tap(find.byKey(const Key('profile-tab-2')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);
      await capture('stage7-profile-favorites');
      await tester.tap(find.byKey(const Key('profile-tab-3')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);
      await capture('stage7-profile-bangumi');
    } else {
      expect(find.text('个人空间加载失败'), findsOneWidget);
      stdout.writeln('profile card API unavailable during this run');
    }

    container
        .read(accountProvider.notifier)
        .authenticated(
          Account(
            mid: 2,
            name: '碧诗',
            avatarUrl: '',
            vip: VipInfo(type: 2, status: 1, expiresAt: DateTime(2027, 8, 19)),
          ),
        );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byKey(const Key('navigation-account')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-popover')), findsOneWidget);
    expect(find.byKey(const Key('account-popover-profile')), findsOneWidget);
    await capture('stage7-account-popover');
    await tester.tap(find.byTooltip('关闭账号资料卡'));
    await tester.pumpAndSettle();
    container.read(accountProvider.notifier).signedOut();
    await tester.pumpAndSettle();

    router.go('/settings');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-check-update')),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('未配置更新源'), findsWidgets);
    await tester.tap(find.byKey(const Key('settings-check-update')));
    await tester.pumpAndSettle();
    expect(find.textContaining('未配置更新源'), findsWidgets);
    await capture('stage7-settings-update');

    await tester.tap(find.byKey(const Key('settings-changelog')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('changelog-modal')), findsOneWidget);
    expect(find.textContaining('未配置更新源'), findsWidgets);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('changelog-modal')),
        matching: find.byTooltip('关闭'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('top-downloads')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-manager')), findsOneWidget);
    expect(find.text('暂无离线任务'), findsOneWidget);
    await capture('stage7-downloads-empty');
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('download-manager')),
        matching: find.byTooltip('关闭'),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 6)));
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

String _visibleTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
    .where((text) => text.trim().isNotEmpty)
    .join(' | ');
