import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../features/anime/models/anime_stream_models.dart';
import 'first_frame_profiler.dart';

/// TEMPORARY PROFILE-ONLY DRIVER. Remove with [FirstFrameProfiler].
///
/// UGC mode:
///   flutter run -d windows --profile \
///     --dart-define=FIRST_FRAME_BVIDS=BV1...,BV2... \
///     --dart-define=FIRST_FRAME_LABELS=cold,hot1,hot2
///
/// PGC A/B/C mode (UGC warm-up, first PGC, second PGC):
///   flutter run -d windows --profile \
///     --dart-define=PGC_PROBE_SEASONS=48800,48800 \
///     --dart-define=PGC_PROBE_EPS=1186433,1190890 \
///     --dart-define=PGC_PROBE_TITLES=单挑荒野,单挑荒野 \
///     --dart-define=PGC_PROBE_LABELS=ugc-warm,pgc-first,pgc-second
class FirstFrameProbeDriver extends StatefulWidget {
  const FirstFrameProbeDriver({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  static const _bvidList = String.fromEnvironment('FIRST_FRAME_BVIDS');
  static const _labelList = String.fromEnvironment('FIRST_FRAME_LABELS');
  static const _pgcSeasons = String.fromEnvironment('PGC_PROBE_SEASONS');
  static const _pgcEpisodes = String.fromEnvironment('PGC_PROBE_EPS');
  static const _pgcTitles = String.fromEnvironment('PGC_PROBE_TITLES');
  static const _pgcLabels = String.fromEnvironment('PGC_PROBE_LABELS');
  static const _pgcUgcBvid = String.fromEnvironment(
    'PGC_PROBE_UGC_BVID',
    defaultValue: 'BV1HG1FzPEzJ',
  );

  @override
  State<FirstFrameProbeDriver> createState() => _FirstFrameProbeDriverState();
}

class _FirstFrameProbeDriverState extends State<FirstFrameProbeDriver> {
  static const _window = Duration(seconds: 4);
  static const _stepWait = Duration(milliseconds: 10000);
  static const _homeWait = Duration(milliseconds: 2500);

  bool _started = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
    final hasUgc = FirstFrameProbeDriver._bvidList.trim().isNotEmpty;
    final hasPgc = FirstFrameProbeDriver._pgcSeasons.trim().isNotEmpty;
    if (!kProfileMode || (!hasUgc && !hasPgc)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_run());
    });
  }

  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.physicalKey == PhysicalKeyboardKey.f8) {
      FirstFrameProfiler.instance.markUser('stutter');
      return true;
    }
    if (event.physicalKey == PhysicalKeyboardKey.f9) {
      FirstFrameProfiler.instance.markUser('smooth');
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  static List<String> _split(String value) =>
      value.split(',').map((item) => item.trim()).toList();

  Future<void> _run() async {
    if (_started) return;
    _started = true;
    final pgcSeasons = _split(FirstFrameProbeDriver._pgcSeasons)
        .where((value) => value.isNotEmpty)
        .toList();
    if (pgcSeasons.isNotEmpty) {
      await _runPgcSequence(pgcSeasons);
    } else {
      await _runUgcSequence();
    }
    debugPrint('[ffp] driver done');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    exit(0);
  }

  Future<void> _runUgcSequence() async {
    final bvids = _split(FirstFrameProbeDriver._bvidList)
        .where((value) => value.isNotEmpty)
        .toList();
    final labels = _split(FirstFrameProbeDriver._labelList);
    if (bvids.isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (var index = 0; index < bvids.length; index++) {
      final label = index < labels.length && labels[index].isNotEmpty
          ? labels[index]
          : 'open$index';
      debugPrint('[ffp] driver open label=$label bvid=${bvids[index]}');
      FirstFrameProfiler.instance.start(label: label, duration: _window);
      try {
        widget.router.go('/player?bvid=${bvids[index]}');
      } catch (error) {
        debugPrint('[ffp] driver navigation failed: $error');
      }
      await Future<void>.delayed(_stepWait);
      try {
        widget.router.go('/');
      } catch (error) {
        debugPrint('[ffp] driver home failed: $error');
      }
      await Future<void>.delayed(_homeWait);
    }
  }

  Future<void> _runPgcSequence(List<String> seasonTexts) async {
    final episodeTexts = _split(FirstFrameProbeDriver._pgcEpisodes);
    final titles = _split(FirstFrameProbeDriver._pgcTitles);
    final labels = _split(FirstFrameProbeDriver._pgcLabels);
    final ugcBvid = FirstFrameProbeDriver._pgcUgcBvid.trim();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    if (ugcBvid.isNotEmpty) {
      final label = labels.isNotEmpty && labels[0].isNotEmpty
          ? labels[0]
          : 'ugc-warm';
      debugPrint('[ffp] driver open label=$label bvid=$ugcBvid (warm-up)');
      FirstFrameProfiler.instance.start(label: label, duration: _window);
      try {
        widget.router.go('/player?bvid=$ugcBvid');
      } catch (error) {
        debugPrint('[ffp] driver UGC navigation failed: $error');
      }
      await Future<void>.delayed(_stepWait);
      await _goHome();
    }

    for (var index = 0; index < seasonTexts.length; index++) {
      final seasonId = int.tryParse(seasonTexts[index]) ?? 0;
      if (seasonId <= 0) continue;
      final epId = index < episodeTexts.length
          ? int.tryParse(episodeTexts[index]) ?? 0
          : 0;
      final title = index < titles.length ? titles[index] : '';
      final labelIndex = ugcBvid.isNotEmpty ? index + 1 : index;
      final label = labelIndex < labels.length && labels[labelIndex].isNotEmpty
          ? labels[labelIndex]
          : (index == 0 ? 'pgc-first' : 'pgc-hot$index');
      debugPrint(
        '[ffp] driver open label=$label season=$seasonId ep=$epId '
        'title=$title',
      );
      FirstFrameProfiler.instance.start(label: label, duration: _window);
      try {
        widget.router.go(
          '/anime/player',
          extra: AnimePlaybackRequest.pgc(
            seasonId: seasonId,
            epId: epId,
            title: title,
          ),
        );
      } catch (error) {
        debugPrint('[ffp] driver PGC navigation failed: $error');
      }
      await Future<void>.delayed(_stepWait);
      if (index != seasonTexts.length - 1) {
        await _goHome();
      }
    }
  }

  Future<void> _goHome() async {
    try {
      widget.router.go('/');
    } catch (error) {
      debugPrint('[ffp] driver home failed: $error');
    }
    await Future<void>.delayed(_homeWait);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
