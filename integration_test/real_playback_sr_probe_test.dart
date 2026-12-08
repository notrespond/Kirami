// TEMPORARY DIAGNOSTIC PROBE — not part of the test suite.
// Plays a real Bilibili DASH stream through PlayerSession, overlays 80
// danmaku comments, prints the actual hwdec/texture/fps/drop/frame-timing
// metrics, and verifies the viewport-clamped texture.
//
// Run with saved cookies when a 1080P stream is needed:
//   flutter test integration_test/real_playback_sr_probe_test.dart -d windows \
//     --dart-define=BILIPURE_PROBE_SAVED_COOKIES=true \
//     --dart-define=BILIPURE_PROBE_PROFILE=videoFsr \
//     --dart-define=BILIPURE_PROBE_TIER=fast
import 'dart:ui' as ui;

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

int _p95(List<int> values) {
  if (values.isEmpty) return 0;
  final sorted = [...values]..sort();
  return sorted[((sorted.length - 1) * 0.95).round()];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real DASH playback metrics', (tester) async {
    MediaKit.ensureInitialized();
    const useSavedCookies = bool.fromEnvironment(
      'BILIPURE_PROBE_SAVED_COOKIES',
    );
    const profileName = String.fromEnvironment(
      'BILIPURE_PROBE_PROFILE',
      defaultValue: 'anime4k',
    );
    const tierName = String.fromEnvironment(
      'BILIPURE_PROBE_TIER',
      defaultValue: 'fast',
    );
    final profile = UpscaleProfile.values.firstWhere(
      (value) => value.name == profileName,
      orElse: () => UpscaleProfile.anime4k,
    );
    final tier = ShaderTier.values.firstWhere(
      (value) => value.name == tierName,
      orElse: () => ShaderTier.fast,
    );
    final cookies = useSavedCookies
        ? await CookieService.create()
        : CookieService(CookieJar());
    final client = BiliDioClient(cookies: cookies);
    await client.initialize();
    addTearDown(client.close);

    final popular = await client.dio.get<Map<String, dynamic>>(
      '/x/web-interface/popular',
      queryParameters: {'ps': 20, 'pn': 1},
    );
    final list = popular.data?['data']?['list'];
    String? bvid;
    int? cid;
    if (list is List) {
      for (final item in list) {
        if (item is Map && item['bvid'] is String) {
          bvid = item['bvid'] as String;
          final value = item['cid'];
          if (value is int && value > 0) cid = value;
          break;
        }
      }
    }
    expect(bvid, isNotNull, reason: 'popular feed unavailable');

    final session = PlayerSession(service: BiliPlaybackService(client));
    session
      ..shaderProfile = profile
      ..shaderTier = tier
      ..preferredQn = 120
      ..fallbackQn = 80;
    addTearDown(session.dispose);

    final frameBuilds = <int>[];
    final frameRasters = <int>[];
    void onTimings(List<ui.FrameTiming> timings) {
      for (final timing in timings) {
        frameBuilds.add(timing.buildDuration.inMicroseconds);
        frameRasters.add(timing.rasterDuration.inMicroseconds);
      }
    }

    SchedulerBinding.instance.addTimingsCallback(onTimings);
    addTearDown(
      () => SchedulerBinding.instance.removeTimingsCallback(onTimings),
    );

    // The production app warms the shared engine after its first frame. Pump a
    // placeholder first so media_kit can create its texture against a live
    // Flutter view instead of blocking on the window/view setup.
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );
    await tester.pump();
    await PlayerEngine.ensureInitialized(session);
    late DanmakuController<String> danmaku;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                controller: PlayerEngine.videoController!,
                controls: NoVideoControls,
              ),
              RepaintBoundary(
                child: DanmakuScreen<String>(
                  option: const DanmakuOption(
                    fontSize: 18,
                    area: 1,
                    safeArea: true,
                    opacity: 0.85,
                    massiveMode: true,
                  ),
                  createdController: (value) => danmaku = value,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    session.setRenderViewport(const Size(1280, 720), 1.0);
    await session.load(bvid!, cid: cid);

    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!(session.ready && session.position > Duration.zero)) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'playback timeout: ready=${session.ready} '
          'pos=${session.position} error=${session.error} '
          'playbackError=${session.playbackError}',
        );
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    for (var i = 0; i < 80; i++) {
      danmaku.addDanmaku(DanmakuContentItem('弹幕 $i'));
    }
    final settle = DateTime.now().add(const Duration(seconds: 3));
    while (DateTime.now().isBefore(settle)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    frameBuilds.clear();
    frameRasters.clear();

    final native = PlayerEngine.player!.platform! as NativePlayer;
    Future<String> read(String name) async {
      try {
        return (await native.getProperty(name)).trim();
      } catch (_) {
        return '';
      }
    }

    final osdW = await read('osd-width');
    final osdH = await read('osd-height');
    final vpW = await read('video-params/w');
    final vpH = await read('video-params/h');
    final hwdec = await read('hwdec-current');
    final interop = await read('hwdec-interop');
    final dumb = await read('gpu-dumb-mode');
    final glsl = await read('glsl-shaders');
    final scale = await read('scale');
    final vf = await read('vf');
    final fpsBefore = await read('estimated-vf-fps');
    final dropsBefore = int.tryParse(await read('frame-drop-count')) ?? 0;

    final sampleEnd = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(sampleEnd)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final fpsAfter = await read('estimated-vf-fps');
    final dropsAfter = int.tryParse(await read('frame-drop-count')) ?? 0;

    debugPrint(
      'PROBE profile=${profile.name} tier=${tier.name} bvid=$bvid cid=$cid '
      'quality=${session.selectedQuality} srcFps=${session.sourceFps} '
      'src=${vpW}x$vpH osd=${osdW}x$osdH '
      'hwdec=$hwdec interop=$interop dumb=$dumb glsl=${glsl.isNotEmpty} '
      'scale=$scale vf=$vf fps=$fpsBefore/$fpsAfter '
      'drops=${dropsAfter - dropsBefore}/10s '
      'buildP95=${_p95(frameBuilds)}us rasterP95=${_p95(frameRasters)}us '
      'frames=${frameBuilds.length} notice=${session.shaderNotice} '
      'shaderError=${session.shaderError}',
    );
    expect(int.tryParse(vpW) ?? 0, greaterThan(0));
    // The player viewport is 1280x720 at DPR 1: the texture must never exceed
    // it (the old implementation forced at least 2560x1440).
    expect(int.tryParse(osdW) ?? 0, lessThanOrEqualTo(1280));
    expect(int.tryParse(osdH) ?? 0, lessThanOrEqualTo(720));
    expect(glsl, isNotEmpty);
    expect(session.shaderError, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 4)));
}
