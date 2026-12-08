import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/providers/app_providers.dart';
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

  testWidgets('real live grid, room playback and anonymous dynamic gate', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final desktop = DesktopWindow.initialize();
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    final key = GlobalKey();
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        biliClientProvider.overrideWith((ref) async => client),
        accountProvider.overrideWith(_AnonymousAccount.new),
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

    final routerContext = tester.element(
      find.byKey(const Key('global-search')),
    );
    GoRouter.of(routerContext).go('/live');
    await tester.pump(const Duration(seconds: 2));

    Future<void> waitFor(bool Function() condition, String label) async {
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          stdout.writeln('timeout texts: ${_texts(tester)}');
          throw StateError('等待超时：$label');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await waitFor(
      () =>
          (container.read(liveRoomsProvider).asData?.value.rooms.isNotEmpty ??
          false),
      '直播列表',
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('直播列表加载失败'), findsNothing);
    const captureDir = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
    Future<void> capture(String name) async {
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

    await tester.pump(const Duration(seconds: 4));
    await capture('phase5-live-grid');

    Future<bool> waitReadyOrError() async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (!DateTime.now().isAfter(deadline)) {
        final ready =
            find.byKey(const Key('live-video')).evaluate().isNotEmpty &&
            find.byKey(const Key('live-controls')).evaluate().isNotEmpty;
        if (ready) return true;
        if (find.text('直播加载失败').evaluate().isNotEmpty) return false;
        await tester.pump(const Duration(milliseconds: 100));
      }
      return false;
    }

    final rooms =
        container.read(liveRoomsProvider).asData?.value.rooms ?? const [];
    var played = false;
    for (final room in rooms.take(10)) {
      GoRouter.of(routerContext).go('/live/${room.roomId}', extra: room);
      await tester.pump();
      played = await waitReadyOrError();
      if (played) break;
    }
    expect(played, isTrue, reason: '没有可播放的公开直播流');
    void expectSingleLineInput(String fieldKey) {
      final field = tester.widget<TextField>(find.byKey(Key(fieldKey)));
      expect(field.maxLines, 1);
      expect(field.style?.height, 1.2);
      expect(field.strutStyle?.forceStrutHeight, isTrue);
      expect(field.textAlignVertical, TextAlignVertical.center);
      expect(field.decoration, isNull);
    }

    expectSingleLineInput('live-danmaku-input');
    expectSingleLineInput('live-chat-input');
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('直播加载失败'), findsNothing);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const Key('live-controls-opacity')),
          )
          .opacity,
      0,
    );
    await capture('phase5-live-player');
    await tester.tapAt(tester.getCenter(find.byKey(const Key('live-video'))));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('live-line')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('线路与协议'), findsOneWidget);
    await capture('phase5-live-line-panel');
    await tester.tapAt(
      tester.getTopLeft(find.byKey(const Key('live-video'))) +
          const Offset(30, 30),
    );
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byKey(const Key('live-quality')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('清晰度'), findsOneWidget);
    await capture('phase5-live-quality-panel');
    await tester.tapAt(
      tester.getTopLeft(find.byKey(const Key('live-video'))) +
          const Offset(30, 30),
    );
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byKey(const Key('live-settings')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('弹幕设置'), findsOneWidget);
    await capture('phase5-live-danmaku-open');
    await tester.tap(find.byKey(const Key('live-settings-close-area')));
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('弹幕设置'), findsNothing);
    expect(find.text('画质增强'), findsNothing);
    await capture('phase5-live-danmaku-closed');
    GoRouter.of(routerContext).go('/dynamic');
    await tester.pump(const Duration(seconds: 2));
    await waitFor(() => find.text('登录后查看关注动态').evaluate().isNotEmpty, '动态登录门禁');
    await capture('phase5-dynamic-gate');
    stdout.writeln('phase5 live grid/player/anonymous dynamic verified');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

String _texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((widget) => widget.data ?? widget.textSpan?.toPlainText() ?? '')
    .where((text) => text.trim().isNotEmpty)
    .join(' | ');
