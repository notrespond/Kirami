import 'dart:async';
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/live/live_session.dart';
import '../core/player/active_player_registry.dart';
import '../core/player/danmaku_mask_controller.dart';
import '../core/player/player_engine.dart';
import '../core/player/player_session.dart';
import '../core/player/shader_service.dart';
import '../features/anime/engine/anime_http_client.dart';
import '../features/anime/engine/webview_sniff_resolver.dart';
import '../features/anime/models/anime_source.dart';
import '../features/anime/models/anime_stream_models.dart';
import '../models/app_settings.dart';
import '../models/home_channel.dart';
import '../providers/app_providers.dart';
import '../core/player/playback_session_controller.dart';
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
  static const _maskBenchBvid = String.fromEnvironment(
    'MEMORY_PROBE_MASK_BVID',
    defaultValue: 'BV1ocoQYpE84',
  );
  static const _pipBvid = String.fromEnvironment(
    'MEMORY_PROBE_PIP_BVID',
    defaultValue: 'BV17a4y1A7t6',
  );
  static const _liveRoomId = int.fromEnvironment(
    'MEMORY_PROBE_LIVE_ROOM_ID',
    defaultValue: 7734200,
  );
  static const _maskBenchPhaseMs = int.fromEnvironment(
    'MEMORY_PROBE_MASK_PHASE_MS',
    defaultValue: 5000,
  );
  static const _maskBenchWarmupMs = int.fromEnvironment(
    'MEMORY_PROBE_MASK_WARMUP_MS',
    defaultValue: 1200,
  );
  static const _maskBenchStartMs = int.fromEnvironment(
    'MEMORY_PROBE_MASK_START_MS',
    defaultValue: 1000,
  );
  static const _maskBenchStartWarmupMs = int.fromEnvironment(
    'MEMORY_PROBE_MASK_START_WARMUP_MS',
    defaultValue: 6000,
  );
  static const _maskBenchAutoStart = bool.fromEnvironment(
    'MEMORY_PROBE_MASK_AUTO_START',
    defaultValue: true,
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
    final raw =
        (envScenario.trim().isNotEmpty
                ? envScenario
                : MemoryProbeDriver._scenario)
            .trim()
            .toLowerCase();
    final steps = raw == 'all'
        ? const ['s1', 's2', 's3', 's4', 's5', 's6']
        : raw
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();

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
          case 's4_idle':
            await _runS4IdleDropCheck();
          case 's5':
            await _runS5DenseDanmakuAndIdleDisposer();
          case 's6':
            await _runS6WebViewAndSniff();
          case 's7':
            await _runS7MaskFeatherBench();
          case 's_pip':
            await _runS8MiniPipPhases();
          case 's_pip_off':
            await _runS8MiniPipPhases(forceEnhancements: false);
          case 's_pip_live':
            await _runS9LivePipPhases();
          case 's_pip_cycle':
            await _runS10PiPExpandAndReturnProbe();
          case 's_pip_paused':
            await _runS11PausedPipProbe();
          case 's_pip_live_cycle':
            await _runS12LivePipCycleProbe();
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

    // Mini-PiP regression check using the global playback session controller.
    final playback = ref.read(playbackSessionProvider);
    final startedPip = await playback.startStandaloneVideoPip(
      MemoryProbeDriver._ugcBvid,
      title: 'MiniPiP Probe',
    );
    if (startedPip) {
      await Future<void>.delayed(const Duration(seconds: 2));
      await _checkpoint('s3_preview_pinned_peak');
      await playback.closeActiveSession();
    }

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

  Future<void> _runS4IdleDropCheck() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S4_IDLE'});
    widget.router.go('/');
    await Future<void>.delayed(const Duration(seconds: 3));
    MemoryProbe.logSnapshot('s4_idle_baseline_home');

    widget.router.go('/player?bvid=${MemoryProbeDriver._ultraBvid}');
    await Future<void>.delayed(const Duration(seconds: 5));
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
    MemoryProbe.logSnapshot('s4_idle_4k_peak');

    widget.router.go('/');
    await Future<void>.delayed(const Duration(seconds: 2));
    MemoryProbe.logSnapshot('s4_idle_home_t2');
    await Future<void>.delayed(const Duration(seconds: 3));
    MemoryProbe.logSnapshot('s4_idle_home_t5');
    await Future<void>.delayed(const Duration(seconds: 3));
    MemoryProbe.logSnapshot('s4_idle_home_t8');
    await Future<void>.delayed(const Duration(seconds: 4));
    MemoryProbe.logSnapshot('s4_idle_home_t12');
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S4_IDLE'});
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
          .resolve(MemoryProbeDriver._sniffUrl, source, cancelToken: midCancel)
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

  Future<void> _runS7MaskFeatherBench() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S7'});
    final window = ref.read(desktopWindowProvider);
    window.setFullScreen(true);
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final logicalSize = view.physicalSize / view.devicePixelRatio;
    MemoryProbe.logEvent(
      's7_env',
      extra: {
        'windowBounds': window.bounds?.toString(),
        'fullScreen': window.isFullScreen,
        'logicalSize':
            '${logicalSize.width.round()}x${logicalSize.height.round()}',
        'physicalSize':
            '${view.physicalSize.width.round()}x${view.physicalSize.height.round()}',
        'dpr': view.devicePixelRatio,
        'phaseCount': 4,
        'phaseMs': MemoryProbeDriver._maskBenchPhaseMs,
        'warmupMs': MemoryProbeDriver._maskBenchWarmupMs,
        'startMs': MemoryProbeDriver._maskBenchStartMs,
      },
    );

    widget.router.go('/player?bvid=${MemoryProbeDriver._maskBenchBvid}');
    PlayerSession? session;

    // Wait for the player session and enable the smart mask early so metadata,
    // index and the first webmask segment load while the video opens.
    final readyWatch = Stopwatch()..start();
    while (readyWatch.elapsed < const Duration(seconds: 35)) {
      final current = ActivePlayerRegistry.session;
      if (current != null) {
        if (!identical(current, session)) {
          session = current;
          current.setDanmakuSmartMask(true, notifyCallback: false);
        }
        if (current.dmMaskMeta != null && !current.danmakuMask.enabled) {
          current.setDanmakuSmartMask(true, notifyCallback: false);
        }
        if (current.ready &&
            current.dmMaskMeta != null &&
            current.danmakuMask.status == DanmakuMaskStatus.active &&
            current.danmakuMask.currentFrame.value != null &&
            current.comments.isNotEmpty) {
          break;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }

    if (session == null) {
      MemoryProbe.logEvent('s7_abort', extra: {'reason': 'no_session'});
      MemoryProbe.logEvent('stage_end', extra: {'stage': 'S7'});
      return;
    }
    final s = session;
    MemoryProbe.logEvent(
      's7_session',
      extra: {
        'bvid': s.video?.bvid,
        'durationMs': s.duration.inMilliseconds,
        'ready': s.ready,
        'playing': s.playing,
        'buffering': s.buffering,
        'sourceSize': '${s.sourceWidth}x${s.sourceHeight}',
        'quality': s.selectedQuality,
        'comments': s.comments.length,
        'mergeDuplicates': s.mergeDuplicateDanmaku,
        'maskStatus': s.danmakuMask.status.name,
        'maskFps': s.dmMaskMeta?.fps,
        'maskEnabled': s.danmakuMask.enabled,
        'playbackError': s.playbackError,
        'error': s.error,
      },
    );
    if (!s.ready ||
        s.danmakuMask.status != DanmakuMaskStatus.active ||
        s.danmakuMask.currentFrame.value == null) {
      MemoryProbe.logEvent(
        's7_abort',
        extra: {
          'reason': 'session_not_ready',
          'ready': s.ready,
          'maskStatus': s.danmakuMask.status.name,
          'playbackError': s.playbackError,
          'error': s.error,
        },
      );
      MemoryProbe.logEvent('stage_end', extra: {'stage': 'S7'});
      return;
    }

    // Dense danmaku stress: disable duplicate merging for the probe without
    // persisting the setting, so repeated comments still fill the stage.
    final savedMergeCallback = s.onDanmakuMergeDuplicatesChanged;
    final originalMerge = s.mergeDuplicateDanmaku;
    s.onDanmakuMergeDuplicatesChanged = null;
    if (s.mergeDuplicateDanmaku) s.setMergeDuplicateDanmaku(false);

    if (!s.playing) {
      await s.togglePlay();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    var startMs = MemoryProbeDriver._maskBenchStartMs;
    if (MemoryProbeDriver._maskBenchAutoStart &&
        s.comments.length >= 300 &&
        s.duration.inSeconds >= 20) {
      final seconds = s.duration.inSeconds + 1;
      final counts = List<int>.filled(seconds + 1, 0);
      for (final comment in s.comments) {
        final second = comment.time.inSeconds;
        if (second >= 0 && second < seconds) counts[second]++;
      }
      const windowSeconds = 30;
      var bestStart = 0;
      var bestSum = 0;
      var running = 0;
      for (var i = 0; i < counts.length; i++) {
        running += counts[i];
        if (i >= windowSeconds) running -= counts[i - windowSeconds];
        if (i >= windowSeconds - 1 && running > bestSum) {
          bestSum = running;
          bestStart = i - windowSeconds + 1;
        }
      }
      if (bestSum > 0) startMs = bestStart * 1000;
      MemoryProbe.logEvent(
        's7_density',
        extra: {
          'totalComments': s.comments.length,
          'durationSec': s.duration.inSeconds,
          'windowSec': windowSeconds,
          'bestStartSec': bestStart,
          'bestWindowComments': bestSum,
          'startMs': startMs,
        },
      );
    }
    // Preload the mask segments covering the measurement window so a slow
    // segment fetch cannot drop the mask mid-phase and skew the A/B timing.
    if (s.duration.inMilliseconds > startMs + 30000) {
      for (final offsetMs in const [0, 10000, 20000]) {
        final targetMs = startMs + offsetMs;
        await s.seek(Duration(milliseconds: targetMs));
        final preloadWatch = Stopwatch()..start();
        while (preloadWatch.elapsed < const Duration(seconds: 5)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (s.danmakuMask.status == DanmakuMaskStatus.active &&
              s.danmakuMask.currentFrame.value != null &&
              (s.position.inMilliseconds - targetMs).abs() < 3000) {
            break;
          }
        }
      }
      MemoryProbe.logEvent('s7_preload_done');
    }
    await s.seek(Duration(milliseconds: startMs));
    final seekWatch = Stopwatch()..start();
    while (seekWatch.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!identical(ActivePlayerRegistry.session, s)) break;
      if (!s.playing && !s.buffering && !s.completed) {
        await s.togglePlay();
      }
      if (s.playing &&
          s.danmakuMask.status == DanmakuMaskStatus.active &&
          s.danmakuMask.currentFrame.value != null &&
          (s.position.inMilliseconds - startMs).abs() < 3000) {
        break;
      }
    }
    // Let the post-seek danmaku stream fill the tracks before measuring.
    await Future<void>.delayed(
      Duration(milliseconds: MemoryProbeDriver._maskBenchStartWarmupMs),
    );
    if (!s.playing && !s.completed) {
      await s.togglePlay();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    s.setDanmakuSmartMask(true, notifyCallback: false);
    MemoryProbe.logEvent(
      's7_prepared',
      extra: {
        'comments': s.comments.length,
        'originalMerge': originalMerge,
        'mergeDuplicates': s.mergeDuplicateDanmaku,
        'sourceSize': '${s.sourceWidth}x${s.sourceHeight}',
        'positionMs': s.position.inMilliseconds,
        'maskStatus': s.danmakuMask.status.name,
      },
    );

    final collector = _S7TimingCollector();
    WidgetsBinding.instance.addTimingsCallback(collector.onTimings);
    final phases = <({String name, bool feather})>[
      (name: 'baseline_1', feather: false),
      (name: 'feather_1', feather: true),
      (name: 'baseline_2', feather: false),
      (name: 'feather_2', feather: true),
    ];
    try {
      for (var i = 0; i < phases.length; i++) {
        final phase = phases[i];
        s.setDanmakuSmartMaskFeather(phase.feather, notifyCallback: false);
        await Future<void>.delayed(
          Duration(milliseconds: MemoryProbeDriver._maskBenchWarmupMs),
        );
        MemoryProbe.logSnapshot('s7_${phase.name}_start');
        final positionStart = s.position.inMilliseconds;
        collector.begin();
        var frameChanges = 0;
        void onFrame() => frameChanges++;
        s.danmakuMask.currentFrame.addListener(onFrame);
        var samples = 0;
        var danmakuSum = 0;
        var danmakuMax = 0;
        var maskStatusLost = false;
        var resumed = 0;
        var sessionReplaced = false;
        final phaseWatch = Stopwatch()..start();
        while (phaseWatch.elapsedMilliseconds <
            MemoryProbeDriver._maskBenchPhaseMs) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (!identical(ActivePlayerRegistry.session, s)) {
            sessionReplaced = true;
            break;
          }
          if (!s.playing &&
              !s.completed &&
              s.playbackError == null &&
              !s.buffering &&
              resumed < 2) {
            resumed++;
            await s.togglePlay();
          }
          final active = s.activeDanmaku.length;
          samples++;
          danmakuSum += active;
          if (active > danmakuMax) danmakuMax = active;
          if (s.danmakuMask.status != DanmakuMaskStatus.active) {
            maskStatusLost = true;
          }
        }
        s.danmakuMask.currentFrame.removeListener(onFrame);
        final timings = collector.end();
        final stats = _summarizeFrameTimings(timings);
        MemoryProbe.logEvent(
          's7_phase',
          extra: {
            'index': i,
            'name': phase.name,
            'feather': phase.feather,
            'durationMs': MemoryProbeDriver._maskBenchPhaseMs,
            'positionStartMs': positionStart,
            'positionEndMs': s.position.inMilliseconds,
            'playing': s.playing,
            'buffering': s.buffering,
            'completed': s.completed,
            'maskStatus': s.danmakuMask.status.name,
            'maskStatusLost': maskStatusLost,
            'maskFrameChanges': frameChanges,
            'maskFpsObserved':
                frameChanges / (MemoryProbeDriver._maskBenchPhaseMs / 1000.0),
            'danmakuAvg': samples == 0 ? 0 : danmakuSum / samples,
            'danmakuMax': danmakuMax,
            'resumed': resumed,
            'sessionReplaced': sessionReplaced,
            'sourceSize': '${s.sourceWidth}x${s.sourceHeight}',
            'playbackError': s.playbackError,
            ...stats,
          },
        );
        MemoryProbe.logSnapshot('s7_${phase.name}_end');
        if (s.completed || !s.playing || sessionReplaced) {
          MemoryProbe.logEvent(
            's7_phase_interrupted',
            extra: {
              'index': i,
              'completed': s.completed,
              'playing': s.playing,
              'buffering': s.buffering,
              'sessionReplaced': sessionReplaced,
              'positionMs': s.position.inMilliseconds,
            },
          );
          if (sessionReplaced) break;
        }
      }
    } finally {
      WidgetsBinding.instance.removeTimingsCallback(collector.onTimings);
      s.setDanmakuSmartMaskFeather(false, notifyCallback: false);
      if (s.mergeDuplicateDanmaku != originalMerge) {
        s.setMergeDuplicateDanmaku(originalMerge);
      }
      s.onDanmakuMergeDuplicatesChanged = savedMergeCallback;
    }
    MemoryProbe.logSnapshot('s7_final');
    MemoryProbe.logEvent('s7_done', extra: {'frames': collector.totalFrames});
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S7'});
  }

  Map<String, Object?> _pipSessionState(
    PlaybackSessionController playback,
    PlayerSession? session,
  ) {
    final s = session;
    final live = playback.liveSession;
    final current = playback.videoSession ?? live;
    final controller = playback.videoController;
    final rect = controller?.rect.value;
    return {
      'hasSession': playback.hasSession,
      'pipActive': playback.pipActive,
      'sameSession': s != null && identical(current, s),
      'hasVideoController': controller != null,
      'controllerId': controller?.id.value,
      'renderedTextureId': controller?.renderedTextureId.value,
      'currentTextureReady': s?.currentTextureReady,
      'pipVideoVisible': s?.pipVideoVisible,
      'controllerRect': rect == null
          ? null
          : '${rect.width.round()}x${rect.height.round()}',
      'ready': s?.ready,
      'firstFrameReady': s?.firstFrameReady,
      'playing': s?.playing,
      'buffering': s?.buffering,
      'audioOnly': s?.audioOnly,
      'pipSessionActive': s?.pipActive,
      'shaderProfile': s?.shaderProfile.name,
      'shaderChainActive': PlayerEngine.shaderChainActive,
      'shaderBusy': s?.shaderBusy,
      'maskEnabled': s?.danmakuSmartMask,
      'maskStatus': s?.danmakuMask.status.name,
      'maskHasFrame': s?.danmakuMask.currentFrame.value != null,
      'activeDanmaku': s?.activeDanmaku.length,
      'sourceSize': s == null ? null : '${s.sourceWidth}x${s.sourceHeight}',
      'engineHasPlayer': PlayerEngine.hasPlayer,
      'engineHasOwner': PlayerEngine.hasOwner,
      'engineHasController': PlayerEngine.videoController != null,
      'engineAttachedOutput': PlayerEngine.hasAttachedVideoOutput,
      'miniVisible': ref.read(miniPipProvider).visible,
      'miniCapsule': ref.read(miniPipProvider).capsule,
      'route': widget.router.routerDelegate.currentConfiguration.uri
          .toString(),
    };
  }

  Future<int> _waitPipVisible(
    bool Function() visible, {
    int timeoutMs = 6000,
  }) async {
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < timeoutMs) {
      if (visible()) return watch.elapsedMilliseconds;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return -1;
  }

  Future<void> _pipStage(
    String name,
    PlaybackSessionController playback,
    PlayerSession? session, {
    Duration steady = const Duration(seconds: 8),
  }) async {
    await Future<void>.delayed(steady);
    MemoryProbe.logEvent(
      'pip_stage',
      extra: {'name': name, ..._pipSessionState(playback, session)},
    );
    MemoryProbe.logSnapshot(name);
  }

  /// Probe-only four-stage mini-PiP measurement:
  /// detail page (shader + smart mask + danmaku) -> in-app mini window ->
  /// audio capsule -> closed/released.
  Future<void> _runS8MiniPipPhases({bool forceEnhancements = true}) async {
    MemoryProbe.logEvent(
      'stage_start',
      extra: {
        'stage': forceEnhancements ? 'S_PIP' : 'S_PIP_OFF',
        'forceEnhancements': forceEnhancements,
      },
    );
    final playback = ref.read(playbackSessionProvider);
    widget.router.go('/player?bvid=${MemoryProbeDriver._pipBvid}');
    PlayerSession? session;
    final readyWatch = Stopwatch()..start();
    while (readyWatch.elapsed < const Duration(seconds: 40)) {
      final current = ActivePlayerRegistry.session;
      if (current != null && !current.isClosed) {
        session = current;
        if (current.ready && current.firstFrameReady && current.playing) {
          break;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (session == null) {
      MemoryProbe.logEvent('pip_abort', extra: {'reason': 'no_session'});
      MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP'});
      return;
    }
    final s = session;
    if (forceEnhancements) {
      // Enable the same enhancement path the user can turn on from the dock.
      // The session starts with enhancement off on every entry by design.
      s.setDanmakuSmartMask(true, notifyCallback: false);
      await s.applyPipeline(
        profile: UpscaleProfile.anime4k,
        tier: ShaderTier.balanced,
        vsr: false,
        driver: s.outputDriver,
        hardwareDecode: true,
        forceUpscale: true,
      );
    } else {
      s.setDanmakuSmartMask(false, notifyCallback: false);
      await s.applyPipeline(
        profile: UpscaleProfile.off,
        tier: s.shaderTier,
        vsr: false,
        driver: s.outputDriver,
        hardwareDecode: true,
        forceUpscale: false,
      );
    }
    final prepWatch = Stopwatch()..start();
    while (prepWatch.elapsed < const Duration(seconds: 20)) {
      final enhancementsReady = !forceEnhancements ||
          (s.danmakuMask.status == DanmakuMaskStatus.active &&
              s.danmakuMask.currentFrame.value != null);
      if (s.ready &&
          s.firstFrameReady &&
          s.playing &&
          !s.shaderBusy &&
          enhancementsReady &&
          s.activeDanmaku.isNotEmpty) {
        break;
      }
      if (!s.playing && s.ready && !s.completed) {
        await s.togglePlay();
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    MemoryProbe.logEvent(
      'pip_prepared',
      extra: {
        'waitedMs': prepWatch.elapsedMilliseconds,
        'forceEnhancements': forceEnhancements,
        ..._pipSessionState(playback, s),
        'hasMaskMeta': s.dmMaskMeta != null,
      },
    );
    // Stage 1: heavy detail page.
    await _pipStage('pip_1_detail', playback, s);

    // Stage 2: enter the in-app mini-PiP through the same page starter the dock
    // uses, which keeps the same decoder/VideoController alive.
    final enteredWatch = Stopwatch()..start();
    final started = await playback.triggerActivePagePip();
    if (!started) {
      await playback.enterVideoPip(
        title: s.video?.title ?? '',
        coverUrl: s.video?.pic ?? '',
      );
      if (mounted) widget.router.go('/');
    }
    final pipWatch = Stopwatch()..start();
    while (pipWatch.elapsed < const Duration(seconds: 8)) {
      if (playback.pipActive &&
          ref.read(miniPipProvider).visible &&
          playback.videoSession == s) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    MemoryProbe.logEvent(
      'pip_entered',
      extra: {
        'triggered': started,
        'transitionMs': enteredWatch.elapsedMilliseconds,
        ..._pipSessionState(playback, s),
      },
    );
    await _pipStage('pip_2_window', playback, s);

    // Stage 3: collapse into the audio-only capsule.
    await playback.setAudioOnly(true);
    ref.read(miniPipProvider.notifier).collapse();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    MemoryProbe.logEvent(
      'pip_capsule_entered',
      extra: _pipSessionState(playback, s),
    );
    await _pipStage('pip_3_capsule', playback, s);

    // Stage 4: close the mini-PiP; engine, shaders and session must be gone.
    await playback.closeActiveSession();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    MemoryProbe.logEvent(
      'pip_closed',
      extra: {
        ..._pipSessionState(playback, s),
        'sessionClosed': s.isClosed,
        'hasPendingIdleRelease': PlayerEngine.hasPendingIdleRelease,
      },
    );
    await _pipStage(
      'pip_4_closed',
      playback,
      s,
      steady: const Duration(seconds: 4),
    );
    MemoryProbe.logEvent(
      'stage_end',
      extra: {'stage': forceEnhancements ? 'S_PIP' : 'S_PIP_OFF'},
    );
  }

  Map<String, Object?> _livePipSessionState(
    PlaybackSessionController playback,
    LiveSession? session,
  ) {
    final live = session ?? playback.liveSession;
    final controller = playback.videoController;
    final rect = controller?.rect.value;
    return {
      'hasSession': playback.hasSession,
      'isLive': playback.isLive,
      'pipActive': playback.pipActive,
      'sameSession': live != null && identical(playback.liveSession, live),
      'hasVideoController': controller != null,
      'controllerId': controller?.id.value,
      'renderedTextureId': controller?.renderedTextureId.value,
      'currentTextureReady': live?.currentTextureReady,
      'pipVideoVisible': live?.pipVideoVisible,
      'controllerRect': rect == null
          ? null
          : '${rect.width.round()}x${rect.height.round()}',
      'ready': live?.ready,
      'playing': live?.playing,
      'buffering': live?.buffering,
      'audioOnly': live?.audioOnly,
      'pipSessionActive': live?.pipActive,
      'receivedDanmaku': live?.receivedDanmakuCount,
      'chatMessages': live?.chatMessages.length,
      'activeDanmaku': live?.activeDanmakuCount,
      'streamQuality': live?.streamQuality,
      'streamFormat': live?.streamFormat,
      'engineHasPlayer': PlayerEngine.hasPlayer,
      'engineHasOwner': PlayerEngine.hasOwner,
      'miniVisible': ref.read(miniPipProvider).visible,
      'miniCapsule': ref.read(miniPipProvider).capsule,
    };
  }

  Future<void> _livePipStage(
    String name,
    PlaybackSessionController playback,
    LiveSession? session, {
    Duration steady = const Duration(seconds: 8),
  }) async {
    await Future<void>.delayed(steady);
    MemoryProbe.logEvent(
      'live_pip_stage',
      extra: {'name': name, ..._livePipSessionState(playback, session)},
    );
    MemoryProbe.logSnapshot(name);
  }

  /// Probe-only four-stage live high-danmaku measurement:
  /// live detail page -> live mini window -> audio capsule -> closed/released.
  Future<void> _runS9LivePipPhases() async {
    const roomId = MemoryProbeDriver._liveRoomId;
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S_PIP_LIVE'});
    final playback = ref.read(playbackSessionProvider);
    widget.router.go('/live/$roomId');
    LiveSession? session;
    final readyWatch = Stopwatch()..start();
    while (readyWatch.elapsed < const Duration(seconds: 30)) {
      final live = playback.liveSession;
      if (live != null && !live.isClosed) {
        session = live;
        if (live.ready && live.playing) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (session == null) {
      MemoryProbe.logEvent('live_pip_abort', extra: {'reason': 'no_session'});
      MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_LIVE'});
      return;
    }
    final live = session;
    // Give the danmaku websocket a moment to accumulate messages so the
    // "detail page" stage includes real high-danmaku rendering workload.
    final danmakuWatch = Stopwatch()..start();
    while (danmakuWatch.elapsed < const Duration(seconds: 8)) {
      if (!live.ready ||
          live.receivedDanmakuCount >= 20 ||
          live.chatMessages.length >= 20) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    MemoryProbe.logEvent(
      'live_pip_prepared',
      extra: {
        'roomId': roomId,
        'waitedMs': readyWatch.elapsedMilliseconds,
        ..._livePipSessionState(playback, live),
      },
    );
    await _livePipStage('live_pip_1_detail', playback, live);

    final enteredWatch = Stopwatch()..start();
    final started = await playback.triggerActivePagePip();
    if (!started) {
      await playback.enterLivePip(room: live.room);
      if (mounted) widget.router.go('/');
    }
    final pipWatch = Stopwatch()..start();
    while (pipWatch.elapsed < const Duration(seconds: 8)) {
      if (playback.pipActive &&
          playback.isLive &&
          ref.read(miniPipProvider).visible) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    MemoryProbe.logEvent(
      'live_pip_entered',
      extra: {
        'triggered': started,
        'transitionMs': enteredWatch.elapsedMilliseconds,
        ..._livePipSessionState(playback, live),
      },
    );
    await _livePipStage('live_pip_2_window', playback, live);

    await playback.setAudioOnly(true);
    ref.read(miniPipProvider.notifier).collapse();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    MemoryProbe.logEvent(
      'live_pip_capsule_entered',
      extra: _livePipSessionState(playback, live),
    );
    await _livePipStage('live_pip_3_capsule', playback, live);

    await playback.closeActiveSession();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    MemoryProbe.logEvent(
      'live_pip_closed',
      extra: {
        ..._livePipSessionState(playback, live),
        'sessionClosed': live.isClosed,
        'hasPendingIdleRelease': PlayerEngine.hasPendingIdleRelease,
      },
    );
    await _livePipStage(
      'live_pip_4_closed',
      playback,
      live,
      steady: const Duration(seconds: 4),
    );
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_LIVE'});
  }

  Future<void> _runS10PiPExpandAndReturnProbe() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S_PIP_CYCLE'});
    final playback = ref.read(playbackSessionProvider);
    widget.router.go('/player?bvid=${MemoryProbeDriver._pipBvid}');
    PlayerSession? session;
    final readyWatch = Stopwatch()..start();
    while (readyWatch.elapsed < const Duration(seconds: 40)) {
      final current = ActivePlayerRegistry.session;
      if (current != null && !current.isClosed) {
        session = current;
        if (current.ready && current.firstFrameReady && current.playing) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (session == null) {
      MemoryProbe.logEvent('cycle_abort', extra: {'reason': 'no_session'});
      return;
    }
    final s = session;
    s.setDanmakuSmartMask(true, notifyCallback: false);
    await s.applyPipeline(
      profile: UpscaleProfile.anime4k,
      tier: ShaderTier.balanced,
      vsr: false,
      driver: s.outputDriver,
      hardwareDecode: true,
      forceUpscale: true,
    );
    await Future<void>.delayed(const Duration(seconds: 4));
    MemoryProbe.logEvent(
      'cycle_detail_ready',
      extra: _pipSessionState(playback, s),
    );
    final started = await playback.triggerActivePagePip();
    final attachWatch = Stopwatch()..start();
    while (attachWatch.elapsed < const Duration(seconds: 10)) {
      if (playback.pipActive &&
          playback.videoController != null &&
          s.playing) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final visibleMs = await _waitPipVisible(() => s.pipVideoVisible);
    await Future<void>.delayed(const Duration(seconds: 2));
    MemoryProbe.logEvent(
      'cycle_pip_attached',
      extra: {
        'triggered': started,
        'route': widget.router.routerDelegate.currentConfiguration.uri
            .toString(),
        'attachMs': attachWatch.elapsedMilliseconds,
        'visibleMs': visibleMs,
        'positionMs': s.position.inMilliseconds,
        'controllerRect': s.videoController?.rect.value?.toString(),
        ..._pipSessionState(playback, s),
      },
    );

    // Collapse to capsule, then expand and verify video comes back without
    // reloading the Player position.
    for (var i = 0; i < 2; i++) {
      final posBefore = s.position.inMilliseconds;
      await playback.setAudioOnly(true);
      ref.read(miniPipProvider.notifier).collapse();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      MemoryProbe.logEvent(
        'cycle_capsule_$i',
        extra: {
          'positionBeforeMs': posBefore,
          'positionMs': s.position.inMilliseconds,
          'hasVideoController': playback.videoController != null,
          ..._pipSessionState(playback, s),
        },
      );
      await playback.setAudioOnly(false);
      ref.read(miniPipProvider.notifier).expandWindow();
      final expandWatch = Stopwatch()..start();
      while (expandWatch.elapsed < const Duration(seconds: 6)) {
        if (playback.videoController != null && s.playing) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final visibleMs = await _waitPipVisible(() => s.pipVideoVisible);
      MemoryProbe.logEvent(
        'cycle_expanded_$i',
        extra: {
          'expandMs': expandWatch.elapsedMilliseconds,
          'visibleMs': visibleMs,
          'positionMs': s.position.inMilliseconds,
          'controllerRect': s.videoController?.rect.value?.toString(),
          ..._pipSessionState(playback, s),
        },
      );
    }

    // Rapid collapse -> expand toggle without waiting for the first operation
    // to finish: exercises the audio-only serialization and controller
    // reattachment while audio keeps running.
    {
      final posBefore = s.position.inMilliseconds;
      unawaited(playback.setAudioOnly(true));
      ref.read(miniPipProvider.notifier).collapse();
      unawaited(playback.setAudioOnly(false));
      ref.read(miniPipProvider.notifier).expandWindow();
      final rapidWatch = Stopwatch()..start();
      while (rapidWatch.elapsed < const Duration(seconds: 8)) {
        if (!playback.isAudioOnly &&
            playback.videoController != null &&
            s.playing) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final visibleMs = await _waitPipVisible(() => s.pipVideoVisible);
      MemoryProbe.logEvent(
        'cycle_rapid',
        extra: {
          'rapidMs': rapidWatch.elapsedMilliseconds,
          'visibleMs': visibleMs,
          'positionBeforeMs': posBefore,
          'positionMs': s.position.inMilliseconds,
          'controllerRect': s.videoController?.rect.value?.toString(),
          ..._pipSessionState(playback, s),
        },
      );
    }

    // Return to the detail page through the same PiP adoption path as the UI.
    final route = playback.restoreLocation;
    if (route != null) {
      final posBefore = s.position.inMilliseconds;
      playback.leavePipForPlayer();
      widget.router.go(route);
      final detailVisibleMs = await _waitPipVisible(() => s.pipVideoVisible);
      await Future<void>.delayed(const Duration(seconds: 3));
      MemoryProbe.logEvent(
        'cycle_returned_detail',
        extra: {
          'route': route,
          'visibleMs': detailVisibleMs,
          'positionBeforeMs': posBefore,
          'positionMs': s.position.inMilliseconds,
          'controllerRect': playback.videoController?.rect.value?.toString(),
          ..._pipSessionState(playback, s),
        },
      );
    }
    widget.router.go('/');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await playback.closeActiveSession();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_CYCLE'});
  }

  Future<void> _runS11PausedPipProbe() async {
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S_PIP_PAUSED'});
    final playback = ref.read(playbackSessionProvider);
    widget.router.go('/player?bvid=${MemoryProbeDriver._pipBvid}');
    PlayerSession? session;
    final readyWatch = Stopwatch()..start();
    while (readyWatch.elapsed < const Duration(seconds: 40)) {
      final current = ActivePlayerRegistry.session;
      if (current != null && !current.isClosed) {
        session = current;
        if (current.ready && current.firstFrameReady && current.playing) {
          break;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (session == null) {
      MemoryProbe.logEvent('paused_pip_abort', extra: {'reason': 'no_session'});
      MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_PAUSED'});
      return;
    }
    final s = session;
    await Future<void>.delayed(const Duration(seconds: 2));
    await s.togglePlay();
    final pauseWatch = Stopwatch()..start();
    while (pauseWatch.elapsed < const Duration(seconds: 5)) {
      if (!s.playing) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    MemoryProbe.logEvent(
      'paused_detail_ready',
      extra: {
        'waitedMs': pauseWatch.elapsedMilliseconds,
        'positionMs': s.position.inMilliseconds,
        ..._pipSessionState(playback, s),
      },
    );
    final started = await playback.triggerActivePagePip();
    if (!started) {
      await playback.enterVideoPip(
        title: s.video?.title ?? '',
        coverUrl: s.video?.pic ?? '',
      );
      if (mounted) widget.router.go('/');
    }
    final attachWatch = Stopwatch()..start();
    while (attachWatch.elapsed < const Duration(seconds: 10)) {
      if (playback.pipActive &&
          playback.videoController != null &&
          ref.read(miniPipProvider).visible) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final visibleMs = await _waitPipVisible(() => s.pipVideoVisible);
    MemoryProbe.logEvent(
      'paused_pip_entered',
      extra: {
        'triggered': started,
        'attachMs': attachWatch.elapsedMilliseconds,
        'visibleMs': visibleMs,
        'positionMs': s.position.inMilliseconds,
        ..._pipSessionState(playback, s),
      },
    );
    await _pipStage('paused_pip_window', playback, s, steady: const Duration(seconds: 8));

    await playback.setAudioOnly(true);
    ref.read(miniPipProvider.notifier).collapse();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    MemoryProbe.logEvent(
      'paused_pip_capsule',
      extra: _pipSessionState(playback, s),
    );
    await playback.setAudioOnly(false);
    ref.read(miniPipProvider.notifier).expandWindow();
    final expandWatch = Stopwatch()..start();
    while (expandWatch.elapsed < const Duration(seconds: 8)) {
      if (playback.videoController != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final expandedVisibleMs = await _waitPipVisible(() => s.pipVideoVisible);
    MemoryProbe.logEvent(
      'paused_pip_expanded',
      extra: {
        'expandMs': expandWatch.elapsedMilliseconds,
        'visibleMs': expandedVisibleMs,
        'positionMs': s.position.inMilliseconds,
        ..._pipSessionState(playback, s),
      },
    );
    await _pipStage('paused_pip_expanded', playback, s, steady: const Duration(seconds: 6));
    final route = playback.restoreLocation;
    if (route != null) {
      playback.leavePipForPlayer();
      widget.router.go(route);
      await Future<void>.delayed(const Duration(seconds: 3));
      MemoryProbe.logEvent(
        'paused_returned_detail',
        extra: {
          'route': route,
          'positionMs': s.position.inMilliseconds,
          ..._pipSessionState(playback, s),
        },
      );
    }
    widget.router.go('/');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await playback.closeActiveSession();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_PAUSED'});
  }

  Future<void> _runS12LivePipCycleProbe() async {
    const roomId = MemoryProbeDriver._liveRoomId;
    MemoryProbe.logEvent('stage_start', extra: {'stage': 'S_PIP_LIVE_CYCLE'});
    final playback = ref.read(playbackSessionProvider);
    widget.router.go('/live/$roomId');
    LiveSession? session;
    final readyWatch = Stopwatch()..start();
    while (readyWatch.elapsed < const Duration(seconds: 30)) {
      final live = playback.liveSession;
      if (live != null && !live.isClosed) {
        session = live;
        if (live.ready && live.playing) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (session == null) {
      MemoryProbe.logEvent('live_cycle_abort', extra: {'reason': 'no_session'});
      MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_LIVE_CYCLE'});
      return;
    }
    final live = session;
    await Future<void>.delayed(const Duration(seconds: 2));
    MemoryProbe.logEvent(
      'live_cycle_detail_ready',
      extra: _livePipSessionState(playback, live),
    );
    final started = await playback.triggerActivePagePip();
    if (!started) {
      await playback.enterLivePip(room: live.room);
      if (mounted) widget.router.go('/');
    }
    final attachWatch = Stopwatch()..start();
    while (attachWatch.elapsed < const Duration(seconds: 10)) {
      if (playback.pipActive &&
          playback.isLive &&
          playback.videoController != null &&
          ref.read(miniPipProvider).visible) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final visibleMs = await _waitPipVisible(() => live.pipVideoVisible);
    MemoryProbe.logEvent(
      'live_cycle_pip_attached',
      extra: {
        'triggered': started,
        'attachMs': attachWatch.elapsedMilliseconds,
        'visibleMs': visibleMs,
        ..._livePipSessionState(playback, live),
      },
    );
    await _livePipStage(
      'live_cycle_window',
      playback,
      live,
      steady: const Duration(seconds: 6),
    );

    await playback.setAudioOnly(true);
    ref.read(miniPipProvider.notifier).collapse();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    MemoryProbe.logEvent(
      'live_cycle_capsule',
      extra: _livePipSessionState(playback, live),
    );
    final restoreWatch = Stopwatch()..start();
    await playback.setAudioOnly(false);
    final restoreMs = restoreWatch.elapsedMilliseconds;
    ref.read(miniPipProvider.notifier).expandWindow();
    final expandWatch = Stopwatch()..start();
    while (expandWatch.elapsed < const Duration(seconds: 8)) {
      if (playback.videoController != null && live.playing) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final loopMs = expandWatch.elapsedMilliseconds;
    final expandedVisibleMs = await _waitPipVisible(
      () => live.pipVideoVisible,
      timeoutMs: 20000,
    );
    MemoryProbe.logEvent(
      'live_cycle_expanded',
      extra: {
        'expandMs': expandWatch.elapsedMilliseconds,
        'restoreMs': restoreMs,
        'loopMs': loopMs,
        'visibleMs': expandedVisibleMs,
        ..._livePipSessionState(playback, live),
      },
    );
    await _livePipStage(
      'live_cycle_expanded_window',
      playback,
      live,
      steady: const Duration(seconds: 4),
    );

    final route = playback.restoreLocation;
    if (route != null) {
      final playingBefore = live.playing;
      playback.leavePipForPlayer();
      widget.router.go(route);
      await Future<void>.delayed(const Duration(seconds: 3));
      MemoryProbe.logEvent(
        'live_cycle_returned_detail',
        extra: {
          'route': route,
          'playingBefore': playingBefore,
          ..._livePipSessionState(playback, live),
        },
      );
    }
    widget.router.go('/');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await playback.closeActiveSession();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    MemoryProbe.logEvent('stage_end', extra: {'stage': 'S_PIP_LIVE_CYCLE'});
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _S7TimingCollector {
  final List<FrameTiming> _timings = [];
  bool _recording = false;
  int totalFrames = 0;

  void onTimings(List<FrameTiming> timings) {
    totalFrames += timings.length;
    if (_recording) _timings.addAll(timings);
  }

  void begin() {
    _timings.clear();
    _recording = true;
  }

  List<FrameTiming> end() {
    _recording = false;
    final copy = List<FrameTiming>.of(_timings);
    _timings.clear();
    return copy;
  }
}

Map<String, Object?> _summarizeFrameTimings(List<FrameTiming> timings) {
  if (timings.isEmpty) {
    return {
      'frameCount': 0,
      'avgRasterUs': null,
      'p50RasterUs': null,
      'p95RasterUs': null,
      'maxRasterUs': null,
      'avgBuildUs': null,
      'p50BuildUs': null,
      'p95BuildUs': null,
      'avgIntervalUs': null,
      'p50IntervalUs': null,
      'fps': null,
      'longIntervals': 0,
    };
  }
  final raster = <int>[];
  final build = <int>[];
  final vsync = <int>[];
  for (final timing in timings) {
    raster.add(timing.rasterDuration.inMicroseconds);
    build.add(timing.buildDuration.inMicroseconds);
    vsync.add(timing.timestampInMicroseconds(FramePhase.vsyncStart));
  }
  raster.sort();
  build.sort();
  vsync.sort();
  double avg(List<int> values) =>
      values.fold<int>(0, (sum, value) => sum + value) / values.length;
  int percentile(List<int> sorted, double p) {
    final index = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[index];
  }

  final intervals = <int>[];
  for (var i = 1; i < vsync.length; i++) {
    final delta = vsync[i] - vsync[i - 1];
    if (delta > 0) intervals.add(delta);
  }
  intervals.sort();
  final intervalAvg = intervals.isEmpty ? null : avg(intervals);
  final medianInterval = intervals.isEmpty
      ? null
      : intervals[(intervals.length - 1) ~/ 2];
  var longIntervals = 0;
  if (medianInterval != null && medianInterval > 0) {
    for (final interval in intervals) {
      if (interval > medianInterval * 1.5) longIntervals++;
    }
  }
  return {
    'frameCount': timings.length,
    'avgRasterUs': avg(raster),
    'p50RasterUs': percentile(raster, 0.5),
    'p95RasterUs': percentile(raster, 0.95),
    'maxRasterUs': raster.last,
    'avgBuildUs': avg(build),
    'p50BuildUs': percentile(build, 0.5),
    'p95BuildUs': percentile(build, 0.95),
    'maxBuildUs': build.last,
    'avgIntervalUs': intervalAvg,
    'p50IntervalUs': medianInterval,
    'p95IntervalUs': intervals.isEmpty ? null : percentile(intervals, 0.95),
    'fps': intervalAvg == null || intervalAvg <= 0
        ? null
        : 1000000 / intervalAvg,
    'longIntervals': longIntervals,
  };
}
