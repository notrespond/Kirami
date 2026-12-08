import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/player/active_player_registry.dart';
import '../core/player/player_engine.dart';
import '../core/player/shader_service.dart';
import '../features/anime/engine/anime_http_client.dart';
import '../features/anime/engine/webview_sniff_resolver.dart';
import '../features/anime/models/anime_source.dart';
import '../features/anime/models/anime_stream_models.dart';
import '../models/app_settings.dart';
import '../models/home_channel.dart';
import '../providers/app_providers.dart';
import '../providers/home_channel_providers.dart';
import '../providers/mini_pip_provider.dart';
import '../providers/player_providers.dart';
import '../providers/preview_playback_provider.dart';
import 'first_frame_profiler.dart';
import 'memory_probe.dart';

/// Probe-only automated scenario driver for reproducible Windows memory
/// baseline and post-fix comparisons.
///
/// Completely inert unless `--dart-define=MEMORY_PROBE_SCENARIO=...` is passed.
class MemoryProbeDriver extends ConsumerStatefulWidget {
  const MemoryProbeDriver({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  static const _scenario = String.fromEnvironment('MEMORY_PROBE_SCENARIO');
  static const _ugcBvid = String.fromEnvironment(
    'MEMORY_PROBE_UGC_BVID',
    defaultValue: 'BV1HG1FzPEzJ',
  );
  static const _denseBvid = String.fromEnvironment(
    'MEMORY_PROBE_DENSE_BVID',
    defaultValue: 'BV1GJ411x7h7',
  );
  static const _ultraBvid = String.fromEnvironment(
    'MEMORY_PROBE_4K_BVID',
    defaultValue: 'BV1SF1szEEmJ',
  );
  static const _sniffUrl = String.fromEnvironment(
    'MEMORY_PROBE_SNIFF_URL',
    defaultValue: 'https://www.agedm.io/',
  );
  static const _exitOnDone = bool.fromEnvironment(
    'MEMORY_PROBE_EXIT',
    defaultValue: true,
  );
  static const _checkpointPauseMs = int.fromEnvironment(
    'MEMORY_PROBE_PAUSE_MS',
    defaultValue: 3500,
  );

  static bool get isActive => _scenario.trim().isNotEmpty;

  @override
  ConsumerState<MemoryProbeDriver> createState() => _MemoryProbeDriverState();
}

class _MemoryProbeDriverState extends ConsumerState<MemoryProbeDriver> {
  bool _started = false;

  @override
  void initState() {
    super.initState();
    if (!MemoryProbeDriver.isActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_run());
    });
  }

  Future<void> _checkpoint(String name) async {
    MemoryProbe.logEvent('checkpoint_enter', extra: {'name': name});
    await Future<void>.delayed(
      const Duration(milliseconds: MemoryProbeDriver._checkpointPauseMs),
    );
    MemoryProbe.logSnapshot(name);
    MemoryProbe.logEvent('checkpoint_exit', extra: {'name': name});
  }

  Future<void> _run() async {
    if (_started) return;
    _started = true;
    MemoryProbe.ensureRegistered();

    // Let desktop.show() and initial home frames settle before driving routes.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;

    final window = ref.read(desktopWindowProvider);
    final bounds = window.bounds;
    final windowSize = bounds == null
        ? 'unknown'
        : '${bounds.width.round()}x${bounds.height.round()}';

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final envScenario = MemoryProbe.enabled
        ? (Platform.environment['KIRAMI_PROBE_SCENARIO'] ?? '')
        : '';
    final raw = (envScenario.trim().isNotEmpty
            ? envScenario
            : MemoryProbeDriver._scenario)
        .trim()
        .toLowerCase();
    final steps = raw == 'all'
        ? const ['s1', 's2', 's3', 's4', 's5', 's6']
        : raw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

    MemoryProbe.logEvent(
      'driver_start',
      extra: {
        'mode': kReleaseMode
            ? 'release'
            : kProfileMode
            ? 'profile'
            : 'debug',
        'dpr': dpr,
        'window': windowSize,
        'steps': steps,
      },
    );

    try {
      for (final step in steps) {
        switch (step) {
          case 's1':
            await _runS1ColdHome();
          case 's2':
            await _runS2HomeChannelsAndPages();
          case 's3':
            await _runS3HoverPreviewAndPip();
          case 's4':
            await _runS4UgcAndPgcLoops();
          case 's5':
            await _runS5DenseDanmakuAndIdleDisposer();
          case 's6':
            await _runS6WebViewAndSniff();
        }
      }
    } catch (error, stack) {
      MemoryProbe.logEvent(
        'driver_error',
        extra: {'error': '$error', 'stack': '$stack'},
      );
    }

    MemoryProbe.logEvent('driver_done');
    if (MemoryProbeDriver._exitOnDone) {
      await PlayerEngine.release();
      WebViewSniffResolver.disposeSharedEngine();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // Exit code 0 via dart:io exit is handled by FirstFrameProbeDriver pattern;
      // use Future/SystemNavigator fallback? Import dart:io directly via MemoryProbe?
      // Better: exit cleanly so external sampler stops right away.
      _exitProcess();
    }
  }

  void _exitProcess() {
    MemoryProbe.logEvent('driver_exit');
    exit(0);
  }

  Future<void> _runS1ColdHome() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S1'});
    widget.router.go('/');
    await Future<void>.delayed(const Duration(seconds: 4));
    await _checkpoint('s1_home_steady');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S1'});
  }

  Future<void> _runS2HomeChannelsAndPages() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S2'});
    widget.router.go('/');
    await Future<void>.delayed(const Duration(milliseconds: 800));

    const channels = [
      HomeChannel.recommend,
      HomeChannel.hot,
      HomeChannel.douga,
      HomeChannel.game,
      HomeChannel.tech,
      HomeChannel.knowledge,
      HomeChannel.music,
    ];

    for (final channel in channels) {
      ref.read(homeChannelProvider.notifier).select(channel);
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      for (var page = 0; page < 3; page++) {
        await ref.read(homeChannelFeedProvider(channel).notifier).loadMore();
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }

    // Visit primary IndexedStack tabs so offscreen pages are built as in real browsing.
    for (final path in const ['/dynamic', '/live', '/anime', '/history', '/']) {
      widget.router.go(path);
      await Future<void>.delayed(const Duration(milliseconds: 1800));
    }

    ref.read(homeChannelProvider.notifier).select(HomeChannel.recommend);
    await _checkpoint('s2_channels_peak');
    await Future<void>.delayed(const Duration(seconds: 5));
    await _checkpoint('s2_home_t5');
    await Future<void>.delayed(const Duration(seconds: 10));
    await _checkpoint('s2_home_t15');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S2'});
  }

  Future<void> _runS3HoverPreviewAndPip() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S3'});
    widget.router.go('/');
    final service = await ref.read(playbackServiceProvider.future);
    final preview = ref.read(previewPlaybackProvider);
    final bvids = [
      MemoryProbeDriver._ugcBvid,
      MemoryProbeDriver._denseBvid,
      MemoryProbeDriver._ultraBvid,
    ];

    for (var round = 0; round < 5; round++) {
      final a = bvids[round % bvids.length];
      final b = bvids[(round + 1) % bvids.length];
      final c = bvids[(round + 2) % bvids.length];

      // Rapid hover A -> B -> C -> enter C
      unawaited(preview.open(service, a));
      await Future<void>.delayed(const Duration(milliseconds: 180));
      preview.stop(a);
      unawaited(preview.open(service, b));
      await Future<void>.delayed(const Duration(milliseconds: 220));
      preview.stop(b);
      unawaited(preview.open(service, c));
      await Future<void>.delayed(const Duration(milliseconds: 350));
      preview.stop(c);

      // Click into player, then return home quickly.
      widget.router.go('/player?bvid=$c');
      await Future<void>.delayed(const Duration(milliseconds: 1800));
      widget.router.go('/');
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }

    // Pinned mini-PiP open & close regression check.
    ref.read(miniPipProvider.notifier).open(
      bvid: MemoryProbeDriver._ugcBvid,
      title: 'MiniPiP Probe',
    );
    await preview.open(service, MemoryProbeDriver._ugcBvid, pin: true);
    await Future<void>.delayed(const Duration(seconds: 2));
    // Hover-like non-forced stop must NOT kill pinned PiP.
    preview.stop(MemoryProbeDriver._ugcBvid);
    await _checkpoint('s3_preview_pinned_peak');
    preview.stop(MemoryProbeDriver._ugcBvid, force: true);
    ref.read(miniPipProvider.notifier).close();

    await Future<void>.delayed(const Duration(seconds: 5));
    await _checkpoint('s3_home_t5');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S3'});
  }

  Future<void> _runS4UgcAndPgcLoops() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S4'});

    // 1) UGC 1080P & 4K/high-res loop (5 rounds)
    for (var round = 1; round <= 5; round++) {
      final bvid = round.isOdd
          ? MemoryProbeDriver._ugcBvid
          : MemoryProbeDriver._ultraBvid;
      FirstFrameProfiler.instance.start(
        label: 's4-ugc-$round',
        duration: const Duration(seconds: 5),
      );
      widget.router.go('/player?bvid=$bvid');
      await Future<void>.delayed(const Duration(seconds: 5));
      if (round == 2 || round == 4) {
        // Test super-resolution on active session without persisting settings.
        final session = ActivePlayerRegistry.session;
        if (session != null) {
          await session.applyPipeline(
            profile: UpscaleProfile.anime4k,
            tier: ShaderTier.balanced,
            vsr: false,
            driver: VideoOutputDriver.gpuNext,
            hardwareDecode: true,
            forceUpscale: true,
          );
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      }
      MemoryProbe.logSnapshot('s4_ugc_round${round}_peak');
      widget.router.go('/');
      await Future<void>.delayed(const Duration(seconds: 5));
      MemoryProbe.logSnapshot('s4_ugc_round${round}_home_t5');
    }

    // 2) PGC loop (5 rounds alternating ep 1 & ep 2, capturing FirstFrameProfiler)
    const eps = [1186433, 1190890];
    for (var round = 1; round <= 5; round++) {
      final epId = eps[(round - 1) % eps.length];
      FirstFrameProfiler.instance.start(
        label: 's4-pgc-$round',
        duration: const Duration(seconds: 5),
      );
      widget.router.go(
        '/anime/player',
        extra: AnimePlaybackRequest.pgc(
          seasonId: 48800,
          epId: epId,
          title: '单挑荒野',
        ),
      );
      await Future<void>.delayed(const Duration(seconds: 6));
      MemoryProbe.logSnapshot('s4_pgc_round${round}_peak');
      widget.router.go('/');
      await Future<void>.delayed(const Duration(seconds: 5));
      MemoryProbe.logSnapshot('s4_pgc_round${round}_home_t5');
    }

    await _checkpoint('s4_after_loops_t5');
    await Future<void>.delayed(const Duration(seconds: 10));
    await _checkpoint('s4_after_loops_t15');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S4'});
  }

  Future<void> _runS5DenseDanmakuAndIdleDisposer() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S5'});
    widget.router.go('/player?bvid=${MemoryProbeDriver._denseBvid}');
    await Future<void>.delayed(const Duration(seconds: 6));
    final session = ActivePlayerRegistry.session;
    MemoryProbe.logSnapshot('s5_danmaku_playing');

    // Pause playback while danmaku items are active.
    if (session != null) {
      await session.togglePlay();
      await Future<void>.delayed(const Duration(seconds: 1));
      MemoryProbe.logSnapshot('s5_danmaku_paused');

      // Hide danmaku while paused (no ticker frames!).
      session.toggleDanmaku();
      await Future<void>.delayed(const Duration(seconds: 2));
      await _checkpoint('s5_danmaku_hidden_idle');

      // Re-show and resume briefly, then exit to static home.
      session.toggleDanmaku();
      await session.togglePlay();
      await Future<void>.delayed(const Duration(seconds: 3));
    }

    widget.router.go('/');
    await Future<void>.delayed(const Duration(seconds: 2));
    await _checkpoint('s5_exit_home_t2');
    await Future<void>.delayed(const Duration(seconds: 5));
    await _checkpoint('s5_exit_home_t7');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S5'});
  }

  Future<void> _runS6WebViewAndSniff() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S6'});

    // 1) BangumiWebViewPage open & close (2 rounds)
    for (var round = 1; round <= 2; round++) {
      widget.router.go(
        '/bangumi?url=${Uri.encodeComponent('https://www.bilibili.com/bangumi/play/ss48800')}',
      );
      await Future<void>.delayed(const Duration(seconds: 5));
      MemoryProbe.logSnapshot('s6_bangumi_wv_round${round}_peak');
      widget.router.go('/');
      await Future<void>.delayed(const Duration(seconds: 4));
      MemoryProbe.logSnapshot('s6_bangumi_wv_round${round}_closed');
    }

    // 2) Dynamic sniff WebView: cancel mid-init + resolve + idle observe
    final client = AnimeHttpClient();
    final resolver = WebViewSniffResolver(client);
    const source = AnimeSource(
      id: 'probe-sniff',
      name: 'ProbeSniff',
      type: AnimeSourceType.htmlCss,
      baseUrl: 'https://www.agedm.io/',
    );

    // Mid-init cancel race test: start sniff then immediately disposeSharedEngine().
    final midCancel = CancelToken();
    unawaited(
      resolver
          .resolve(
            MemoryProbeDriver._sniffUrl,
            source,
            cancelToken: midCancel,
          )
          .catchError(
            (_) => const AnimeResolvedStream(
              url: '',
              kind: AnimeStreamKind.unknown,
            ),
          ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));
    midCancel.cancel('probe_mid_init_cancel');
    WebViewSniffResolver.disposeSharedEngine();
    await Future<void>.delayed(const Duration(seconds: 3));
    await _checkpoint('s6_sniff_mid_init_disposed');

    // Real sniff run (with 8s cancel timeout so it stays deterministic).
    final sniffCancel = CancelToken();
    Timer(const Duration(seconds: 8), () {
      if (!sniffCancel.isCancelled) sniffCancel.cancel('probe_timeout');
    });
    try {
      await resolver.resolve(
        MemoryProbeDriver._sniffUrl,
        source,
        cancelToken: sniffCancel,
      );
    } catch (_) {}
    await _checkpoint('s6_sniff_after_task');
    await Future<void>.delayed(const Duration(seconds: 10));
    await _checkpoint('s6_sniff_idle_t10');
    WebViewSniffResolver.disposeSharedEngine();
    await Future<void>.delayed(const Duration(seconds: 3));
    await _checkpoint('s6_sniff_disposed');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S6'});
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
