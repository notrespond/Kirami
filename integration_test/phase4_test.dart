import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:bilipure/ui/widgets/comment_tile.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real home feed, player sidebar and search', (tester) async {
    MediaKit.ensureInitialized();
    final desktop = DesktopWindow.initialize();
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    final key = GlobalKey();
    final settingsDirectory = await Directory.systemTemp.createTemp(
      'bilipure-phase4-settings-',
    );
    addTearDown(() async {
      if (await settingsDirectory.exists()) {
        await settingsDirectory.delete(recursive: true);
      }
    });
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        biliClientProvider.overrideWith((ref) async => client),
        accountProvider.overrideWith(_AnonymousAccount.new),
        settingsStoreProvider.overrideWithValue(
          SettingsStore(directory: settingsDirectory),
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
          stdout.writeln('timeout texts: ${visibleTexts(tester)}');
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

    await waitFor(
      () => find.byType(BiliVideoCard).evaluate().isNotEmpty,
      '首页推荐',
    );
    expect(find.text('推荐加载失败'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await capture('phase4-home');

    await tester.tap(find.byType(BiliVideoCard).first);
    await tester.pump();
    await waitFor(
      () =>
          find.byKey(const Key('player-video')).evaluate().isNotEmpty &&
          find.byKey(const Key('player-position')).evaluate().isNotEmpty,
      '播放器打开',
    );
    String positionText() =>
        tester.widget<Text>(find.byKey(const Key('player-position'))).data ??
        '';
    String currentTimeText() => positionText().split(' / ').first.trim();
    await waitFor(() => currentTimeText() != '00:00', '播放位置前进');
    await waitFor(
      () => find
          .byKey(const Key('player-stage-loading-opacity'))
          .evaluate()
          .isEmpty,
      '首帧加载遮罩退出',
    );
    expect(find.byKey(const Key('player-video')), findsOneWidget);
    expect(find.text('选集与推荐'), findsOneWidget);
    expect(find.byKey(const Key('player-tab-comments')), findsOneWidget);

    await tester.tap(find.byKey(const Key('player-tab-comments')));
    await tester.pump();
    await waitFor(
      () =>
          find.byType(CommentTile).evaluate().isNotEmpty ||
          find.text('暂无评论').evaluate().isNotEmpty,
      '评论加载',
    );
    await tester.pump(const Duration(seconds: 2));
    await capture('phase4-player-comments');
    final playingPosition = positionText();

    await tester.tap(find.byKey(const Key('danmaku-input')));
    await tester.pump(const Duration(milliseconds: 350));
    await capture('phase4-dock-focused');
    await tester.ensureVisible(find.byKey(const Key('comment-input')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const Key('comment-input')));
    await tester.pump(const Duration(milliseconds: 350));
    await capture('phase4-comment-composer');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    final routerContext = tester.element(
      find.byKey(const Key('global-search')),
    );
    GoRouter.of(routerContext).go('/search?q=动画');
    await tester.pump();
    await waitFor(
      () => find.byType(BiliVideoCard).evaluate().isNotEmpty,
      '搜索结果',
    );
    expect(find.byType(TabBar), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await capture('phase4-search');

    GoRouter.of(routerContext).go('/settings');
    await tester.pump();
    await waitFor(() => find.text('外观').evaluate().isNotEmpty, '设置页');
    expect(find.text('画面与超分管线'), findsOneWidget);
    expect(find.text('解码与流媒体'), findsOneWidget);
    expect(find.text('存储'), findsOneWidget);
    await tester.tap(find.byTooltip('天依蓝'));
    await tester.pumpAndSettle();
    final settingsContext = tester.element(find.text('设置').first);
    var settingsTheme = Theme.of(settingsContext);
    expect(
      settingsTheme.colorScheme.primary,
      AppPalette.tianyiBlue.primaryFor(Brightness.dark),
    );
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    settingsTheme = Theme.of(tester.element(find.text('设置').first));
    expect(settingsTheme.brightness, Brightness.light);
    expect(
      settingsTheme.colorScheme.primary,
      AppPalette.tianyiBlue.primaryFor(Brightness.light),
    );
    await tester.tap(find.byKey(const Key('settings-reset')));
    await tester.pumpAndSettle();
    final resetTheme = Theme.of(tester.element(find.text('设置').first));
    expect(resetTheme.brightness, Brightness.dark);
    expect(
      resetTheme.colorScheme.primary,
      AppPalette.deepSea.primaryFor(Brightness.dark),
    );
    await capture('phase4-settings');
    await tester.ensureVisible(find.text('存储'));
    await tester.pump(const Duration(milliseconds: 350));
    await capture('phase4-settings-storage');
    stdout.writeln('phase4 ui position=$playingPosition');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

String visibleTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
    .where((text) => text.trim().isNotEmpty)
    .join(' | ');
