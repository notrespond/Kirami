import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/preview_playback_provider.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('command palette and quick peek work on real home data', (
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

    Future<void> waitFor(bool Function() condition, String label) async {
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('timeout waiting for $label');
        }
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> settleRealTime(int milliseconds) async {
      final end = DateTime.now().add(Duration(milliseconds: milliseconds));
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    await waitFor(
      () => find.byType(BiliVideoCard).hitTestable().evaluate().isNotEmpty,
      'real home cards',
    );
    await settleRealTime(1200);

    const captureDir = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
    if (captureDir.isNotEmpty) {
      await Directory(captureDir).create(recursive: true);
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await waitFor(
      () =>
          find.byKey(const Key('command-palette-input')).evaluate().isNotEmpty,
      'command palette',
    );
    await settleRealTime(300);
    expect(find.text('切换画质增强：Anime4K'), findsOneWidget);
    if (captureDir.isNotEmpty) {
      await _capture(key, '$captureDir/phase2-command-palette.png');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    final card = find.byType(BiliVideoCard).hitTestable().first;
    final cardCenter = tester.getCenter(card);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(cardCenter);
    await settleRealTime(300);
    expect(find.byKey(const Key('preview-progress-line')), findsOneWidget);
    final cardBvid = tester.widget<BiliVideoCard>(card).video.bvid;
    await settleRealTime(2500);
    final preview = container.read(previewPlaybackProvider);
    expect(preview.bvid, cardBvid);
    expect(preview.ready, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.tapAt(cardCenter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await waitFor(
      () => find.byKey(const Key('quick-peek-close')).evaluate().isNotEmpty,
      'quick peek drawer',
    );
    await settleRealTime(3000);
    expect(find.byKey(const Key('quick-peek-open-player')), findsOneWidget);
    if (captureDir.isNotEmpty) {
      await _capture(key, '$captureDir/phase2-quick-peek.png');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await waitFor(
      () => find.byKey(const Key('quick-peek-close')).evaluate().isEmpty,
      'quick peek close',
    );
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 4)));
}

Future<void> _capture(GlobalKey key, String path) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  await File(path).writeAsBytes(bytes!.buffer.asUint8List());
  image.dispose();
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}
