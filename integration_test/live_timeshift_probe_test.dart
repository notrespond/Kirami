// Real Bilibili live-room probe for the media_kit/libmpv timeshift mechanics:
// tier option mapping/readback, demand-driven demuxer-cache-state observation,
// PTS-relative window math, pause buffering, seek/return-to-edge, runtime tier
// updates, low-memory contraction and player disposal memory release.
// Not part of the offline unit-test suite.
import 'dart:io';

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

Future<String> _workingSet(int processId) async {
  final result = await Process.run('powershell', [
    '-NoProfile',
    '-Command',
    '(Get-Process -Id $processId).WorkingSet64',
  ]);
  return result.stdout.toString().trim();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real Bilibili live timeshift mechanics probe', (tester) async {
    MediaKit.ensureInitialized();
    final processId = pid;
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    addTearDown(client.close);
    final info = await BiliLiveService(client).playInfo(6, qn: 250);
    final source = info.sources.firstWhere(
      (item) => item.format == 'flv' && item.codec == 'avc',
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
    Future<String> prop(String name) async =>
        (await native.getProperty(name)).trim();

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
    var cacheCallbacks = 0;
    var speedCallbacks = 0;
    double? latestSpeed;
    final cacheMonitor = LiveCacheStateMonitor(
      libmpvPath: resolveLiveLibmpvPath(),
      parentHandleAddress: parentHandleAddress,
    );
    final cacheSubscription = cacheMonitor.states.listen((parsed) {
      latestCache = parsed;
      cacheCallbacks++;
    });
    final speedSubscription = cacheMonitor.speeds.listen((speed) {
      latestSpeed = speed;
      speedCallbacks++;
    });
    addTearDown(() async {
      await cacheMonitor.close();
      await cacheSubscription.cancel();
      await speedSubscription.cancel();
    });
    try {
      await cacheMonitor.start();
    } catch (error) {
      fail('start live cache monitor failed: $error');
    }

    Future<bool> applyPolicy(LiveTimeshiftPolicy policy, {bool verify = true}) async {
      for (final entry in policy.mpvOptions.entries) {
        await native.command(['set', entry.key, entry.value]);
      }
      if (!verify) return true;
      for (final key in const ['cache', 'force-seekable', 'demuxer-max-back-bytes']) {
        final expected = policy.mpvOptions[key]!;
        final actual = await prop(key);
        if (key == 'demuxer-max-back-bytes') {
          if (int.tryParse(actual.split('.').first) != int.parse(expected)) {
            return false;
          }
        } else if (actual.toLowerCase() != expected.toLowerCase()) {
          return false;
        }
      }
      return true;
    }

    LiveTimeshiftWindow? currentWindow() {
      final cache = latestCache;
      if (cache == null) return null;
      final range = cache.selectRange(positionSeconds);
      if (range == null) return null;
      return LiveTimeshiftWindow(
        seekableStart: range.start,
        seekableEnd: range.end,
        positionSeconds: positionSeconds,
      );
    }

    Future<void> pumpUntil(
      bool Function() condition,
      String label, {
      Duration timeout = const Duration(seconds: 35),
    }) async {
      final deadline = DateTime.now().add(timeout);
      var polls = 0;
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail(
            'timeout waiting for $label: position=$positionSeconds '
            'cache=$latestCache errors=$errors',
          );
        }
        polls++;
        if (polls % 25 == 0) {
          debugPrint(
            'PROBE wait[$label] polls=$polls pos=$positionSeconds '
            'cacheCallbacks=$cacheCallbacks errors=${errors.length}',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    // The flutter-test-hosted Windows process in this sandbox gets
    // `CertOpenSystemStoreW("ROOT") == NULL` with GetLastError=5, so mpv's
    // OpenSSL trust store imports zero anchors and TLS verification always
    // fails here (the same bundled libmpv verifies fine from Python). Disable
    // verification for this local diagnostic probe only; production code never
    // writes tls-verify.
    await native.command(['set', 'tls-verify', 'no']);
    await applyPolicy(LiveTimeshiftPolicy.forTier(LiveTimeshiftCacheTier.mb128));
    debugPrint(
      'PROBE start pid=$processId rss=${ProcessInfo.currentRss} '
      'workingSet=${await _workingSet(processId)} host=${Uri.parse(source.url).host} '
      'cache=${await prop('cache')} force=${await prop('force-seekable')} '
      'back=${await prop('demuxer-max-back-bytes')} '
      'readahead=${await prop('demuxer-readahead-secs')}',
    );
    await player.open(Media(source.url, httpHeaders: source.headers));
    await pumpUntil(
      () => (positionSeconds > 0 && latestCache != null) || errors.isNotEmpty,
      'first live frames + cache-state observation',
      timeout: const Duration(seconds: 15),
    );
    expect(errors, isEmpty, reason: 'mpv failed to open live stream');

    final firstWindow = currentWindow()!;
    await pumpUntil(
      () => (currentWindow()?.cachedWindowSeconds ?? 0) >= 12,
      'cached window >= 12s',
      timeout: const Duration(seconds: 25),
    );
    final playWindow = currentWindow()!;
    debugPrint(
      'PROBE playing pos=${playWindow.positionSeconds.toStringAsFixed(2)} '
      'range=[${playWindow.seekableStart.toStringAsFixed(2)},'
      '${playWindow.seekableEnd.toStringAsFixed(2)}] '
      'window=${playWindow.cachedWindowSeconds.toStringAsFixed(2)} '
      'behind=${playWindow.behindLiveSeconds.toStringAsFixed(2)} '
      'progress=${playWindow.progress.toStringAsFixed(3)} '
      'cacheCallbacks=$cacheCallbacks speedCallbacks=$speedCallbacks '
      'latestSpeed=$latestSpeed firstWindow='
      '${firstWindow.cachedWindowSeconds.toStringAsFixed(2)} '
      'errors=${errors.length}',
    );
    expect(errors, isEmpty);
    expect(cacheCallbacks, greaterThan(0));
    expect(speedCallbacks, greaterThan(0));
    expect(playWindow.cachedWindowSeconds, greaterThanOrEqualTo(12));
    expect(playWindow.seekableEnd, greaterThan(playWindow.seekableStart));

    // Watch ~30s of live content, then record bounded cache/memory before
    // exercising pause/rewind/runtime tier updates.
    await pumpUntil(
      () => positionSeconds >= 30,
      'watch 30s of live playback',
      timeout: const Duration(seconds: 40),
    );
    debugPrint(
      'PROBE watched30 pos=${positionSeconds.toStringAsFixed(2)} '
      'cacheCallbacks=$cacheCallbacks '
      'rss=${ProcessInfo.currentRss} '
      'workingSet=${await _workingSet(processId)}',
    );

    // Pause: playback position must freeze while the demuxer keeps buffering.
    await player.pause();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final pausedAt = positionSeconds;
    final pausedWindow = currentWindow()!.cachedWindowSeconds;
    await Future<void>.delayed(const Duration(seconds: 6));
    final afterPause = currentWindow()!;
    debugPrint(
      'PROBE paused pos=${afterPause.positionSeconds.toStringAsFixed(2)} '
      'pausedAt=${pausedAt.toStringAsFixed(2)} '
      'window=${afterPause.cachedWindowSeconds.toStringAsFixed(2)} '
      'startWindow=${pausedWindow.toStringAsFixed(2)} '
      'behind=${afterPause.behindLiveSeconds.toStringAsFixed(2)} '
      'cacheCallbacks=$cacheCallbacks',
    );
    expect(afterPause.positionSeconds, closeTo(pausedAt, 0.5));
    expect(afterPause.cachedWindowSeconds, greaterThan(pausedWindow + 2));

    // Seek back 20s inside the real seekable range and confirm the PTS target.
    final seekTarget = afterPause.targetForBehind(20);
    await player.seek(
      Duration(
        microseconds: (seekTarget * Duration.microsecondsPerSecond).round(),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    final afterSeek = currentWindow()!;
    debugPrint(
      'PROBE seekBack target=${seekTarget.toStringAsFixed(2)} '
      'pos=${afterSeek.positionSeconds.toStringAsFixed(2)} '
      'behind=${afterSeek.behindLiveSeconds.toStringAsFixed(2)} '
      'progress=${afterSeek.progress.toStringAsFixed(3)}',
    );
    expect(afterSeek.positionSeconds, closeTo(seekTarget, 2.5));
    expect(afterSeek.behindLiveSeconds, greaterThan(10));

    await player.play();
    await Future<void>.delayed(const Duration(seconds: 2));
    final afterResume = currentWindow()!;
    debugPrint(
      'PROBE resumed pos=${afterResume.positionSeconds.toStringAsFixed(2)} '
      'behind=${afterResume.behindLiveSeconds.toStringAsFixed(2)}',
    );
    expect(afterResume.behindLiveSeconds, greaterThan(9));

    // Return to live edge.
    final edgeTarget = afterResume.targetForBehind(0);
    await player.seek(
      Duration(
        microseconds: (edgeTarget * Duration.microsecondsPerSecond).round(),
      ),
    );
    await pumpUntil(
      () => (currentWindow()?.behindLiveSeconds ?? double.infinity) <=
          kLiveEdgeThresholdSeconds,
      'return to live edge',
      timeout: const Duration(seconds: 6),
    );
    final edgeWindow = currentWindow()!;
    debugPrint(
      'PROBE liveEdge pos=${edgeWindow.positionSeconds.toStringAsFixed(2)} '
      'range=[${edgeWindow.seekableStart.toStringAsFixed(2)},'
      '${edgeWindow.seekableEnd.toStringAsFixed(2)}] '
      'behind=${edgeWindow.behindLiveSeconds.toStringAsFixed(2)}',
    );

    // Runtime tier update 256 MB -> off.
    expect(
      await applyPolicy(LiveTimeshiftPolicy.forTier(LiveTimeshiftCacheTier.mb256)),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    debugPrint(
      'PROBE tier256 cache=${await prop('cache')} '
      'force=${await prop('force-seekable')} '
      'back=${await prop('demuxer-max-back-bytes')}',
    );
    expect(await prop('demuxer-max-back-bytes'), '${LiveTimeshiftCacheTier.mb256.bytes}');

    final cacheBeforeOff = latestCache;
    expect(
      await applyPolicy(LiveTimeshiftPolicy.forTier(LiveTimeshiftCacheTier.off)),
      isTrue,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    debugPrint(
      'PROBE off cache=${await prop('cache')} '
      'force=${await prop('force-seekable')} '
      'back=${await prop('demuxer-max-back-bytes')} '
      'cacheStatePresent=${latestCache != null}',
    );
    expect(await prop('cache'), 'no');
    expect(await prop('force-seekable'), 'no');
    expect(await prop('demuxer-max-back-bytes'), '0');
    final offCache = latestCache;
    debugPrint(
      'PROBE cacheBeforeOff window='
      '${cacheBeforeOff?.selectRange(positionSeconds)?.duration} '
      'afterOff window=${offCache?.selectRange(positionSeconds)?.duration}',
    );

    // Re-enable then simulate PiP/audio-capsule low-memory policy contraction.
    expect(
      await applyPolicy(LiveTimeshiftPolicy.forTier(LiveTimeshiftCacheTier.mb512)),
      isTrue,
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(
      await prop('demuxer-max-back-bytes'),
      '${LiveTimeshiftCacheTier.mb512.bytes}',
    );
    expect(
      await applyPolicy(
        LiveTimeshiftPolicy.forTier(
          LiveTimeshiftCacheTier.mb512,
          lowMemory: true,
        ),
      ),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    debugPrint(
      'PROBE lowMemory cache=${await prop('cache')} '
      'force=${await prop('force-seekable')} '
      'back=${await prop('demuxer-max-back-bytes')} '
      'readahead=${await prop('demuxer-readahead-secs')}',
    );
    expect(await prop('cache'), 'no');
    expect(await prop('force-seekable'), 'no');
    expect(await prop('demuxer-max-back-bytes'), '0');
    expect(await applyPolicy(LiveTimeshiftPolicy.forTier(LiveTimeshiftCacheTier.mb128)), isTrue);

    final beforeCloseWorkingSet = await _workingSet(processId);
    debugPrint(
      'PROBE beforeClose rss=${ProcessInfo.currentRss} '
      'workingSet=$beforeCloseWorkingSet',
    );
    disposed = true;
    await player.dispose();
    await Future<void>.delayed(const Duration(seconds: 1));
    debugPrint(
      'PROBE afterClose rss=${ProcessInfo.currentRss} '
      'workingSet=${await _workingSet(processId)}',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 3)));
}
