// Real Bilibili live-room stability probe for the timeshift edge state machine:
// watches a real stream for over one minute while feeding the exact production
// LiveTimeshiftTracker/LiveTimeshiftSnapshot logic, verifying that HLS/FLV
// segment steps never drop liveEdge or rewind the pinned 1.0 progress, then
// performs a real ~30s rewind and return-to-live seek.
// Not part of the offline unit-test suite.
import 'dart:math' as math;

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_cache_monitor.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real live stream stays pinned at liveEdge for 60s and seeks cleanly', (
    tester,
  ) async {
    MediaKit.ensureInitialized();
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    addTearDown(client.close);
    final info = await BiliLiveService(client).playInfo(6, qn: 250);
    debugPrint(
      'PROBE formats=${info.sources.map((s) => '${s.format}/${s.codec}').toSet().toList()}',
    );
    final source = info.sources.firstWhere(
      (item) => item.format == 'fmp4' || item.format == 'ts',
      orElse: () => info.sources.first,
    );

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );
    await tester.pump();
    final player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 32 * 1024 * 1024,
        logLevel: MPVLogLevel.error,
      ),
    );
    var disposed = false;
    addTearDown(() async {
      if (!disposed) await player.dispose();
    });
    final native = player.platform! as NativePlayer;
    final parentHandleAddress = await native.handle;
    final errors = <String>[];
    final errorSub = player.stream.error.listen((error) {
      errors.add(error);
      debugPrint('PROBE mpv-error: $error');
    });
    addTearDown(errorSub.cancel);
    var positionSeconds = 0.0;
    final posSub = player.stream.position.listen((value) {
      positionSeconds =
          value.inMicroseconds / Duration.microsecondsPerSecond;
    });
    addTearDown(posSub.cancel);
    LiveDemuxerCacheState? latestCache;
    final cacheMonitor = LiveCacheStateMonitor(
      libmpvPath: resolveLiveLibmpvPath(),
      parentHandleAddress: parentHandleAddress,
    );
    final cacheSubscription = cacheMonitor.states.listen((parsed) {
      latestCache = parsed;
    });
    addTearDown(() async {
      await cacheMonitor.close();
      await cacheSubscription.cancel();
    });
    await cacheMonitor.start();

    // The flutter-test-hosted Windows process in this sandbox has no access to
    // the Windows certificate store (`CertOpenSystemStoreW` -> ACCESS_DENIED),
    // so mpv's OpenSSL trust store is empty inside this diagnostic probe only.
    // Production code keeps mpv's default TLS verification untouched.
    await native.command(['set', 'tls-verify', 'no']);
    for (final entry in LiveTimeshiftPolicy.forTier(
      LiveTimeshiftCacheTier.mb128,
    ).mpvOptions.entries) {
      await native.command(['set', entry.key, entry.value]);
    }
    await native.command(['set', 'keep-open', 'yes']);
    debugPrint(
      'PROBE start host=${Uri.parse(source.url).host} '
      'format=${source.format}/${source.codec} cache=${await native.getProperty('cache')} '
      'back=${await native.getProperty('demuxer-max-back-bytes')}',
    );
    await player.open(Media(source.url, httpHeaders: source.headers));

    LiveTimeshiftWindow? currentWindow() {
      final cache = latestCache;
      if (cache == null || positionSeconds <= 0) return null;
      final range = cache.selectRange(positionSeconds);
      if (range == null) return null;
      final window = LiveTimeshiftWindow(
        seekableStart: range.start,
        seekableEnd: range.end,
        positionSeconds: positionSeconds,
      );
      return window.cachedWindowSeconds > 0 ? window : null;
    }

    Future<void> waitUntil(
      bool Function() condition,
      String label, {
      Duration timeout = const Duration(seconds: 25),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail(
            'timeout waiting for $label: pos=$positionSeconds '
            'window=${currentWindow()?.cachedWindowSeconds} errors=$errors',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    await waitUntil(
      () =>
          (currentWindow()?.cachedWindowSeconds ?? 0) >= 12 ||
          errors.isNotEmpty,
      'initial 12s cache window',
    );
    expect(errors, isEmpty);
    final tracker = LiveTimeshiftTracker();
    var observedSeconds = 0.0;
    final watchStart = DateTime.now();
    var lastEnd = currentWindow()!.seekableEnd;
    var endStepCount = 0;
    var maxStep = 0.0;
    var minRawBehind = double.infinity;
    var maxRawBehind = 0.0;
    var samples = 0;
    var engagedSamples = 0;
    while (DateTime.now().difference(watchStart).inSeconds < 62) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final window = currentWindow();
      if (window == null) continue;
      final endStep = window.seekableEnd - lastEnd;
      if (endStep > 1.0) {
        endStepCount++;
        maxStep = math.max(maxStep, endStep);
      }
      lastEnd = math.max(lastEnd, window.seekableEnd);
      minRawBehind = math.min(minRawBehind, window.behindLiveSeconds);
      maxRawBehind = math.max(maxRawBehind, window.behindLiveSeconds);
      final state = tracker.update(
        window: window,
        userPaused: false,
        playing: true,
        alignmentPending: false,
      );
      final snapshot = LiveTimeshiftSnapshot(
        tier: LiveTimeshiftCacheTier.mb128,
        state: state,
        seekableStart: window.seekableStart,
        seekableEnd: window.seekableEnd,
        positionSeconds: window.positionSeconds,
      );
      samples++;
      if (state is! LiveTimeshiftAtEdge || snapshot.progress != 1.0) {
        engagedSamples++;
        debugPrint(
          'PROBE liveEdge violation pos=${window.positionSeconds.toStringAsFixed(2)} '
          'range=[${window.seekableStart.toStringAsFixed(2)},'
          '${window.seekableEnd.toStringAsFixed(2)}] '
          'behind=${window.behindLiveSeconds.toStringAsFixed(2)} '
          'state=$state progress=${snapshot.progress}',
        );
      }
      if (samples % 50 == 0) {
        debugPrint(
          'PROBE watching ${DateTime.now().difference(watchStart).inSeconds}s '
          'pos=${window.positionSeconds.toStringAsFixed(2)} '
          'range=[${window.seekableStart.toStringAsFixed(2)},'
          '${window.seekableEnd.toStringAsFixed(2)}] '
          'behind=${window.behindLiveSeconds.toStringAsFixed(2)} '
          'progress=${snapshot.progress} state=$state',
        );
      }
    }
    observedSeconds = DateTime.now().difference(watchStart).inSeconds.toDouble();
    debugPrint(
      'PROBE watched seconds=$observedSeconds samples=$samples '
      'endSteps=$endStepCount maxStep=${maxStep.toStringAsFixed(2)} '
      'rawBehind=[${minRawBehind.toStringAsFixed(2)},${maxRawBehind.toStringAsFixed(2)}] '
      'engagedSamples=$engagedSamples errors=${errors.length}',
    );
    expect(errors, isEmpty);
    expect(observedSeconds, greaterThanOrEqualTo(60));
    expect(samples, greaterThan(100));
    expect(engagedSamples, 0, reason: 'liveEdge must never drop or rewind during normal viewing');

    // Rewind ~30s using the real player and production tracker/snapshot logic.
    final windowBeforeRewind = currentWindow()!;
    final seekBehind = math.min(30.0, windowBeforeRewind.cachedWindowSeconds - 4.0);
    expect(seekBehind, greaterThan(5));
    final target = windowBeforeRewind.targetForBehind(seekBehind);
    tracker.anchorSeek(seekBehind);
    await player.seek(
      Duration(
        microseconds: (target * Duration.microsecondsPerSecond).round(),
      ),
    );
    await waitUntil(
      () => (positionSeconds - target).abs() <= 3.0,
      'rewind seek landing',
      timeout: const Duration(seconds: 12),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final rewoundWindow = currentWindow()!;
    final rewoundState = tracker.update(
      window: rewoundWindow,
      userPaused: false,
      playing: true,
      alignmentPending: false,
    );
    final rewoundSnapshot = LiveTimeshiftSnapshot(
      tier: LiveTimeshiftCacheTier.mb128,
      state: rewoundState,
      seekableStart: rewoundWindow.seekableStart,
      seekableEnd: rewoundWindow.seekableEnd,
      positionSeconds: rewoundWindow.positionSeconds,
    );
    debugPrint(
      'PROBE rewound target=${target.toStringAsFixed(2)} '
      'pos=${rewoundWindow.positionSeconds.toStringAsFixed(2)} '
      'state=$rewoundState behind=${rewoundSnapshot.behindLiveSeconds.toStringAsFixed(2)} '
      'progress=${rewoundSnapshot.progress.toStringAsFixed(3)} '
      'badge=${rewoundSnapshot.badgeLabel}',
    );
    expect(rewoundState, isA<LiveTimeshiftBehind>());
    expect(rewoundSnapshot.progress, inInclusiveRange(0.0, 1.0));
    expect(rewoundSnapshot.badgeLabel, startsWith('-'));

    // Return to live edge and verify pinned 1.0 / LIVE immediately. Production
    // LiveSession bypasses tracker updates while the edge seek is pending, so
    // the probe checks immediate disengagement and feeds the settled window.
    final endAtReturn = currentWindow()!.seekableEnd;
    tracker.returnToLiveEdge();
    expect(tracker.isEngaged, isFalse);
    final immediateWindow = currentWindow()!;
    final immediateSnapshot = LiveTimeshiftSnapshot(
      tier: LiveTimeshiftCacheTier.mb128,
      state: const LiveTimeshiftAtEdge(),
      seekableStart: immediateWindow.seekableStart,
      seekableEnd: immediateWindow.seekableEnd,
      positionSeconds: immediateWindow.positionSeconds,
    );
    expect(immediateSnapshot.progress, 1.0);
    expect(immediateSnapshot.badgeLabel, 'LIVE');
    await player.seek(
      Duration(
        microseconds: (endAtReturn * Duration.microsecondsPerSecond).round(),
      ),
    );
    await waitUntil(
      () => positionSeconds >= endAtReturn - 3.0,
      'return to live edge landing',
      timeout: const Duration(seconds: 12),
    );
    final edgeWindow = currentWindow()!;
    final edgeState = tracker.update(
      window: edgeWindow,
      userPaused: false,
      playing: true,
      alignmentPending: false,
    );
    final edgeSnapshot = LiveTimeshiftSnapshot(
      tier: LiveTimeshiftCacheTier.mb128,
      state: edgeState,
      seekableStart: edgeWindow.seekableStart,
      seekableEnd: edgeWindow.seekableEnd,
      positionSeconds: edgeWindow.positionSeconds,
    );
    debugPrint(
      'PROBE returned immediateProgress=${immediateSnapshot.progress} '
      'immediateBadge=${immediateSnapshot.badgeLabel} '
      'pos=${edgeWindow.positionSeconds.toStringAsFixed(2)} '
      'range=[${edgeWindow.seekableStart.toStringAsFixed(2)},'
      '${edgeWindow.seekableEnd.toStringAsFixed(2)}] '
      'state=$edgeState progress=${edgeSnapshot.progress} badge=${edgeSnapshot.badgeLabel} '
      'errors=${errors.length}',
    );
    expect(errors, isEmpty);
    expect(edgeState, isA<LiveTimeshiftAtEdge>());
    expect(edgeSnapshot.progress, 1.0);
    expect(edgeSnapshot.badgeLabel, 'LIVE');

    disposed = true;
    await player.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 3)));
}
