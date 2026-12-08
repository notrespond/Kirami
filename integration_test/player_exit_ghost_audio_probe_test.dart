// TEMPORARY DIAGNOSTIC PROBE — not part of the default unit-test run.
//
// Reproduces the PGC fast-exit path against a real libmpv instance and a real
// free Bilibili PGC episode (《单挑荒野》第一集，限免). Each cycle enters the unified anime player, waits
// 200/600/1500 ms, presses Esc (the same route the page uses for keyboard
// exit), then watches the shared mpv for 5 s:
//   * no `playing` event may appear after the page was popped;
//   * the shared volume must stay at 0 until a new page initializes it;
//   * the persisted settings volume must remain untouched.
//
// Run on Windows with a writable TEMP:
//   $env:TEMP="$PWD\build\probe-tmp"; $env:TMP=$env:TEMP
//   flutter test integration_test/player_exit_ghost_audio_probe_test.dart -d windows
import 'dart:async';
import 'dart:io';

import 'package:bilipure/app.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/router/app_router.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/state/anime_progress_store.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_player_page.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  final end = DateTime.now().add(duration);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('probe condition timed out after $timeout');
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PGC fast exit never resumes audio at 200/600/1500 ms', (
    tester,
  ) async {
    final root = Directory(
      'build/pgc-exit-probe-${DateTime.now().millisecondsSinceEpoch}',
    ).absolute;
    await root.create(recursive: true);
    final cookies = await CookieService.create(directory: root);
    final client = BiliDioClient(cookies: cookies);
    addTearDown(client.close);
    final settings = SettingsStore(directory: root);
    final progress = AnimeProgressStore(directory: root);
    const initial = AppSettings(playerVolume: 80);
    final desktop = DesktopWindow.initialize();

    // Root-cause check: the startup warm-up must never claim `_owner` from a
    // session that already initialized the shared engine. Ownership theft was
    // what made exit's `suspend()` silently skip `stop()`.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    final owner = Object();
    final initializing = PlayerEngine.ensureInitialized(owner);
    var engineReady = false;
    unawaited(initializing.then((_) => engineReady = true));
    for (var index = 0; index < 100 && !engineReady; index++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await initializing;
    expect(PlayerEngine.isOwnedBy(owner), isTrue);
    await PlayerEngine.warmUp();
    expect(
      PlayerEngine.isOwnedBy(owner),
      isTrue,
      reason: 'PlayerEngine.warmUp must not steal the active owner',
    );
    // Start from the same muted state a previous exit leaves behind, so the
    // per-cycle `volume == 0` assertion measures the exit path and not the
    // engine's default 100% volume.
    await PlayerEngine.player?.setVolume(0);
    addTearDown(PlayerEngine.release);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          desktopWindowProvider.overrideWithValue(desktop),
          settingsStoreProvider.overrideWithValue(settings),
          animeProgressStoreProvider.overrideWithValue(progress),
          initialSettingsProvider.overrideWithValue(initial),
          biliClientProvider.overrideWith((ref) async => client),
        ],
        child: const BiliPureApp(),
      ),
    );
    desktop.show();
    await _pumpFor(tester, const Duration(seconds: 1));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(BiliPureApp)),
      listen: false,
    );
    final router = container.read(routerProvider);
    var sawPlayback = 0;

    Future<void> enterAndExit(Duration delay) async {
      unawaited(
        router.push(
          '/anime/player',
          extra: AnimePlaybackRequest.pgc(
            seasonId: 48800,
            epId: 1186433,
            title: '单挑荒野',
          ),
        ),
      );
      await _waitUntil(
        tester,
        () => find.byType(AnimePlayerPage).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
      );
      await _pumpFor(tester, delay);
      final before = PlayerEngine.player;
      if (before != null &&
          (before.state.playing || before.state.position > Duration.zero)) {
        sawPlayback++;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await _waitUntil(
        tester,
        () => find.byType(AnimePlayerPage).evaluate().isEmpty,
        timeout: const Duration(seconds: 5),
      );

      var sawPlaying = false;
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
        final player = PlayerEngine.player;
        if (player != null && player.state.playing) sawPlaying = true;
      }
      expect(
        sawPlaying,
        isFalse,
        reason: 'ghost audio appeared after exit at ${delay.inMilliseconds}ms',
      );
      final player = PlayerEngine.player;
      expect(player?.state.playing ?? false, isFalse);
      if (player != null) {
        expect(
          player.state.volume,
          closeTo(0, 0.01),
          reason: 'exit must leave the shared mpv muted',
        );
      }
      expect(tester.takeException(), isNull);
      await _pumpFor(tester, const Duration(milliseconds: 400));
    }

    for (final milliseconds in [200, 600, 1500]) {
      for (var attempt = 0; attempt < 5; attempt++) {
        debugPrint(
          '[exit-probe] delay=${milliseconds}ms attempt=${attempt + 1}/5',
        );
        await enterAndExit(Duration(milliseconds: milliseconds));
      }
    }

    // Re-enter once after all exits: the saved volume must be restored from
    // settings instead of the 0 used for exit silence.
    unawaited(
      router.push(
        '/anime/player',
        extra: AnimePlaybackRequest.pgc(
          seasonId: 48800,
          epId: 1186433,
          title: '单挑荒野',
        ),
      ),
    );
    await _waitUntil(
      tester,
      () => find.byType(AnimePlayerPage).evaluate().isNotEmpty,
      timeout: const Duration(seconds: 10),
    );
    await _waitUntil(tester, () {
      final player = PlayerEngine.player;
      return player != null && player.state.volume > 79;
    }, timeout: const Duration(seconds: 20));
    expect(PlayerEngine.player?.state.volume, closeTo(80, 1));
    expect(container.read(appSettingsProvider).playerVolume, 80);
    debugPrint('[exit-probe] sawPlaybackBeforeExit=$sawPlayback/15');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await _waitUntil(
      tester,
      () => find.byType(AnimePlayerPage).evaluate().isEmpty,
      timeout: const Duration(seconds: 5),
    );
    await _pumpFor(tester, const Duration(seconds: 5));
    expect(PlayerEngine.player?.state.playing ?? false, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
