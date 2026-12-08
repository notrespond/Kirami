import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/app.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/ambient_glow_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/home_channel_providers.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('home floating stage renders real channels', (tester) async {
    final desktop = DesktopWindow.initialize();
    final cookies = CookieService(CookieJar());
    final client = BiliDioClient(cookies: cookies);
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

    Future<void> settleRealTime(int milliseconds) async {
      final end = DateTime.now().add(Duration(milliseconds: milliseconds));
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    Future<void> waitFor(bool Function() condition, String label) async {
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('timeout waiting for $label');
        }
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    await waitFor(
      () => find.byType(BiliVideoCard).hitTestable().evaluate().isNotEmpty,
      'real home feed',
    );
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byKey(const Key('desktop-navigation')), findsOneWidget);
    expect(find.byKey(const Key('floating-main-stage')), findsOneWidget);
    expect(find.byKey(const Key('gallery-stage-dots')), findsOneWidget);
    expect(find.byKey(const Key('cinema-ambient-glow')), findsOneWidget);
    expect(find.byKey(const Key('home-refresh')), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    final standardCard = find.byType(BiliVideoCard).hitTestable();
    await mouse.moveTo(tester.getCenter(standardCard.first));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(container.read(ambientGlowProvider).active, isTrue);

    const captureDir = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
    if (captureDir.isNotEmpty) {
      await Directory(captureDir).create(recursive: true);
      await _capture(key, '$captureDir/home-stage-recommend.png');
      await _capture(key, '$captureDir/home-stage-hover.png');
    }

    await tester.pump(const Duration(milliseconds: 600));
    if (captureDir.isNotEmpty) {
      await _capture(key, '$captureDir/home-stage-card-hover.png');
    }

    await tester.tap(find.byKey(const Key('home-channel-hot')));
    await tester.pump(const Duration(milliseconds: 250));
    await waitFor(
      () => find.byType(BiliVideoCard).hitTestable().evaluate().isNotEmpty,
      'hot feed',
    );
    await tester.pump(const Duration(seconds: 2));

    await tester.tap(find.byKey(const Key('home-channel-game')));
    await waitFor(
      () => find.byKey(const Key('region-sort-popular')).evaluate().isNotEmpty,
      'region tools',
    );
    await tester.pump(const Duration(milliseconds: 250));
    await waitFor(
      () => find.byType(BiliVideoCard).hitTestable().evaluate().isNotEmpty,
      'game ranking feed',
    );
    await tester.pump(const Duration(seconds: 2));

    await tester.tap(find.byKey(const Key('region-sort-latest')));
    await tester.pump(const Duration(milliseconds: 250));
    await waitFor(
      () => find.byType(BiliVideoCard).hitTestable().evaluate().isNotEmpty,
      'latest region fallback feed',
    );
    await tester.pump(const Duration(seconds: 3));
    if (captureDir.isNotEmpty) {
      await _capture(key, '$captureDir/home-stage-region.png');
    }

    await tester.tap(find.byKey(const Key('home-channel-bangumi')));
    await waitFor(
      () => find.byKey(const Key('bangumi-schedule-all')).evaluate().isNotEmpty,
      'bangumi channel',
    );
    await settleRealTime(3000);
    final shelf = container.read(bangumiShelfProvider).asData?.value;
    expect(shelf, isNotNull);
    expect(shelf!.items.first.coverUrl, startsWith('https://'));
    expect(find.byKey(const Key('bangumi-filter-all')), findsOneWidget);
    if (captureDir.isNotEmpty) {
      await _capture(key, '$captureDir/home-stage-bangumi.png');
    }

    await tester.tap(find.byKey(const Key('bangumi-schedule-monday')));
    await tester.pump(const Duration(seconds: 3));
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
