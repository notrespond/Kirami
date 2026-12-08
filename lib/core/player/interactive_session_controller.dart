import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;

import '../../models/interactive_video.dart';
import '../../models/playback_stream.dart';
import '../../models/video_detail.dart';
import '../network/api_exception.dart';
import 'bili_playback_service.dart';
import 'interactive_script_engine.dart';

typedef InteractiveStreamFetcher =
    Future<PlaybackStreamInfo> Function(int cid, CancelToken cancelToken);

typedef InteractiveNodeOpener =
    Future<void> Function({
      required int cid,
      required PlaybackStreamInfo stream,
      required Duration startPosition,
      required String edgeTitle,
      required bool isBranchSwitch,
    });

/// Owns the Stein interactive-video graph state, variable storage, countdown
/// timers, and branch stream prefetching for a single [PlayerSession].
class InteractiveSessionController {
  InteractiveSessionController({
    required this.service,
    required this.onNotify,
    required this.onPauseVideo,
  });

  final BiliPlaybackService service;
  final VoidCallback onNotify;
  final Future<void> Function() onPauseVideo;

  VideoDetail? _video;
  int graphVersion = 0;
  InteractiveEdgeInfo? currentEdge;
  InteractiveQuestion? activeQuestion;
  List<InteractiveChoice> activeChoices = const [];
  Map<String, InteractiveHiddenVar> _variables = const {};
  List<InteractiveHiddenVar> visibleVariables = const [];
  Duration countdownRemaining = Duration.zero;
  Duration countdownTotal = Duration.zero;
  bool switchingBranch = false;
  String? interactiveError;

  final Set<int> _pausedEdgeIds = {};
  final Set<int> _resolvedEdgeIds = {};
  final Map<int, PlaybackStreamInfo> _prefetchCache = {};
  Timer? _countdownTimer;
  CancelToken? _branchCancel;
  CancelToken? _prefetchCancel;
  int _epoch = 0;
  bool _disposed = false;
  bool _ended = false;
  InteractiveStreamFetcher? _streamFetcher;
  InteractiveNodeOpener? _nodeOpener;

  bool get isInteractive => _video?.isInteractive == true && graphVersion > 0;
  bool get hasEnded => isInteractive && (currentEdge?.isLeaf ?? false) && _ended;
  bool get isAtDecision => isInteractive && activeQuestion != null;
  List<InteractiveStoryNode> get storyList =>
      currentEdge?.storyList ?? const [];
  bool get canBacktrack =>
      isInteractive &&
      !(currentEdge?.noBacktracking ?? false) &&
      storyList.length > 1;

  void reset() {
    _epoch++;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _branchCancel?.cancel();
    _branchCancel = null;
    _prefetchCancel?.cancel();
    _prefetchCancel = null;
    _video = null;
    graphVersion = 0;
    currentEdge = null;
    activeQuestion = null;
    activeChoices = const [];
    _variables = const {};
    visibleVariables = const [];
    countdownRemaining = Duration.zero;
    countdownTotal = Duration.zero;
    switchingBranch = false;
    interactiveError = null;
    _pausedEdgeIds.clear();
    _resolvedEdgeIds.clear();
    _prefetchCache.clear();
    _ended = false;
    _streamFetcher = null;
    _nodeOpener = null;
  }

  void dispose() {
    _disposed = true;
    reset();
  }

  /// Initializes the root Stein edge for an interactive [detail] and returns
  /// the authoritative initial `cid` and optional `startPosition` in ms.
  Future<({int cid, Duration startPosition})?> initialize({
    required VideoDetail detail,
    required int seedCid,
    required InteractiveStreamFetcher streamFetcher,
    required InteractiveNodeOpener nodeOpener,
    required CancelToken cancelToken,
  }) async {
    reset();
    if (!detail.isInteractive) return null;
    _video = detail;
    _streamFetcher = streamFetcher;
    _nodeOpener = nodeOpener;
    final epoch = ++_epoch;
    try {
      final meta = await service.fetchPlayerInteractionMeta(
        detail.bvid,
        cid: seedCid,
        aid: detail.aid,
        cancelToken: cancelToken,
      );
      if (_stale(epoch, cancelToken)) return null;
      if (meta.graphVersion <= 0) {
        interactiveError = '互动剧情图信息不可用';
        onNotify();
        return null;
      }
      graphVersion = meta.graphVersion;
      final edge = await service.fetchSteinEdgeInfo(
        bvid: detail.bvid,
        aid: detail.aid,
        graphVersion: graphVersion,
        edgeId: 0,
        cancelToken: cancelToken,
      );
      if (_stale(epoch, cancelToken)) return null;
      _applyEdge(edge);
      _schedulePrefetch(edge, detail);
      final targetCid = edge.resolveCid(fallbackCid: seedCid) ?? seedCid;
      final startMs = edge.currentStoryNode?.startPosMs ?? 0;
      onNotify();
      return (
        cid: targetCid,
        startPosition: startMs > 0
            ? Duration(milliseconds: startMs)
            : Duration.zero,
      );
    } catch (error) {
      if (_stale(epoch, cancelToken)) return null;
      interactiveError = _friendlyError(error);
      debugPrint('[stein] init failed bvid=${detail.bvid}: $error');
      onNotify();
      return null;
    }
  }

  void onPositionUpdate(Duration position, Duration duration) {
    final edge = currentEdge;
    if (!isInteractive || edge == null || _disposed || switchingBranch) return;
    if (_ended &&
        (duration <= Duration.zero ||
            position < duration - const Duration(milliseconds: 500))) {
      _ended = false;
      onNotify();
    }
    if (edge.isLeaf || edge.questions.isEmpty) return;

    final currentQuestion = activeQuestion;
    if (currentQuestion != null) {
      final trigger = resolveQuestionTriggerPosition(currentQuestion, duration);
      if (position < trigger - const Duration(milliseconds: 250) &&
          (duration <= Duration.zero ||
              position < duration - const Duration(milliseconds: 500))) {
        _clearActivePrompt();
        _pausedEdgeIds.remove(edge.edgeId);
        _resolvedEdgeIds.remove(edge.edgeId);
        onNotify();
      }
      return;
    }

    if (_resolvedEdgeIds.contains(edge.edgeId)) return;
    final question = _firstActionableQuestion(edge);
    if (question == null) return;

    final trigger = resolveQuestionTriggerPosition(question, duration);
    if (position >= trigger) {
      _activateQuestion(question, edge);
    }
  }

  void onPlaybackCompleted(Duration duration) {
    final edge = currentEdge;
    if (!isInteractive || edge == null || _disposed || switchingBranch) return;
    if (edge.isLeaf) {
      _ended = true;
      onNotify();
      return;
    }
    final question = _firstActionableQuestion(edge);
    if (question == null) return;
    if (activeQuestion == null && !_resolvedEdgeIds.contains(edge.edgeId)) {
      _activateQuestion(question, edge);
      return;
    }
    if (activeQuestion != null && !question.pauseVideo) {
      final fallback = _defaultOrFirstChoice(activeChoices);
      if (fallback != null) {
        unawaited(selectChoice(fallback));
      }
    }
  }

  Future<void> selectChoice(InteractiveChoice choice) async {
    final detail = _video;
    final edge = currentEdge;
    if (detail == null || edge == null || !isInteractive || switchingBranch) {
      return;
    }
    _resolvedEdgeIds.add(edge.edgeId);
    _clearActivePrompt();
    if (choice.nativeAction.isNotEmpty) {
      _variables = InteractiveScriptEngine.applyNativeAction(
        choice.nativeAction,
        _variables,
      );
      visibleVariables = _visibleVars(_variables);
    }
    await _transitionToEdge(
      detail: detail,
      targetEdgeId: choice.edgeId,
      fallbackCid: choice.cid,
    );
  }

  Future<void> jumpToStoryNode(InteractiveStoryNode node) async {
    final detail = _video;
    final edge = currentEdge;
    if (detail == null ||
        edge == null ||
        !isInteractive ||
        edge.noBacktracking ||
        switchingBranch) {
      return;
    }
    _clearActivePrompt();
    _ended = false;
    await _transitionToEdge(
      detail: detail,
      targetEdgeId: node.edgeId,
      fallbackCid: node.cid,
      explicitStartPosition: node.startPosMs > 0
          ? Duration(milliseconds: node.startPosMs)
          : Duration.zero,
    );
  }

  Future<void> restartStory() async {
    final detail = _video;
    if (detail == null || !isInteractive || switchingBranch) return;
    _clearActivePrompt();
    _variables = const {};
    visibleVariables = const [];
    _pausedEdgeIds.clear();
    _resolvedEdgeIds.clear();
    _ended = false;
    await _transitionToEdge(
      detail: detail,
      targetEdgeId: 0,
      fallbackCid: detail.cid,
      explicitStartPosition: Duration.zero,
    );
  }

  Future<void> _transitionToEdge({
    required VideoDetail detail,
    required int targetEdgeId,
    required int fallbackCid,
    Duration? explicitStartPosition,
  }) async {
    final streamFetcher = _streamFetcher;
    final nodeOpener = _nodeOpener;
    if (streamFetcher == null || nodeOpener == null) return;

    _branchCancel?.cancel();
    final branchCancel = _branchCancel = CancelToken();
    final epoch = ++_epoch;
    switchingBranch = true;
    interactiveError = null;
    onNotify();
    try {
      InteractiveEdgeInfo nextEdge;
      try {
        nextEdge = await service.fetchSteinEdgeInfo(
          bvid: detail.bvid,
          aid: detail.aid,
          graphVersion: graphVersion,
          edgeId: targetEdgeId,
          cancelToken: branchCancel,
        );
      } on BiliApiException catch (error) {
        if (error.code != 99003 || _stale(epoch, branchCancel)) rethrow;
        // 99003 means creator updated the story graph; refresh graph_version
        // once and restart from root node.
        final seedCid = currentEdge?.resolveCid() ?? detail.cid;
        final meta = await service.fetchPlayerInteractionMeta(
          detail.bvid,
          cid: seedCid,
          aid: detail.aid,
          cancelToken: branchCancel,
        );
        if (_stale(epoch, branchCancel) || meta.graphVersion <= 0) rethrow;
        graphVersion = meta.graphVersion;
        _variables = const {};
        _pausedEdgeIds.clear();
        _resolvedEdgeIds.clear();
        nextEdge = await service.fetchSteinEdgeInfo(
          bvid: detail.bvid,
          aid: detail.aid,
          graphVersion: graphVersion,
          edgeId: 0,
          cancelToken: branchCancel,
        );
        interactiveError = '剧情图已更新，已从起点重新加载';
      }
      if (_stale(epoch, branchCancel)) return;

      final targetCid =
          nextEdge.resolveCid(fallbackCid: fallbackCid) ?? fallbackCid;
      if (targetCid <= 0) {
        throw const FormatException('互动分支缺少视频 CID');
      }
      final stream =
          _prefetchCache.remove(targetCid) ??
          await streamFetcher(targetCid, branchCancel);
      if (_stale(epoch, branchCancel)) return;

      _resolvedEdgeIds.remove(nextEdge.edgeId);
      _applyEdge(nextEdge);
      _ended = false;
      final startPos =
          explicitStartPosition ??
          Duration(milliseconds: nextEdge.currentStoryNode?.startPosMs ?? 0);
      await nodeOpener(
        cid: targetCid,
        stream: stream,
        startPosition: startPos,
        edgeTitle: nextEdge.title,
        isBranchSwitch: true,
      );
      if (_stale(epoch, branchCancel)) return;
      _schedulePrefetch(nextEdge, detail);
    } catch (error) {
      if (!_stale(epoch, branchCancel)) {
        interactiveError = _friendlyError(error);
      }
    } finally {
      if (!_disposed && epoch == _epoch) {
        switchingBranch = false;
        onNotify();
      }
    }
  }

  void _applyEdge(InteractiveEdgeInfo edge) {
    currentEdge = edge;
    _variables = InteractiveScriptEngine.mergeVariables(
      _variables,
      edge.hiddenVars,
    );
    visibleVariables = _visibleVars(_variables);
  }

  InteractiveQuestion? _firstActionableQuestion(InteractiveEdgeInfo edge) {
    for (final q in edge.questions) {
      if (q.choices.isNotEmpty) return q;
    }
    return null;
  }

  void _activateQuestion(
    InteractiveQuestion question,
    InteractiveEdgeInfo edge,
  ) {
    var filtered = InteractiveScriptEngine.filterVisibleChoices(
      question.choices,
      _variables,
    );
    if (filtered.isEmpty) {
      filtered = [
        for (final c in question.choices)
          if (!c.isHidden) c,
      ];
    }
    if (filtered.isEmpty) return;

    activeQuestion = question;
    activeChoices = filtered;

    if (question.pauseVideo && _pausedEdgeIds.add(edge.edgeId)) {
      unawaited(onPauseVideo());
    }

    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (question.duration > Duration.zero) {
      countdownTotal = question.duration;
      countdownRemaining = question.duration;
      final startedAt = DateTime.now();
      final epoch = _epoch;
      _countdownTimer = Timer.periodic(const Duration(milliseconds: 100), (
        timer,
      ) {
        if (_disposed || epoch != _epoch || activeQuestion == null) {
          timer.cancel();
          return;
        }
        final elapsed = DateTime.now().difference(startedAt);
        final left = countdownTotal - elapsed;
        if (left <= Duration.zero) {
          countdownRemaining = Duration.zero;
          timer.cancel();
          _countdownTimer = null;
          onNotify();
          final fallback = _defaultOrFirstChoice(activeChoices);
          if (fallback != null) {
            unawaited(selectChoice(fallback));
          }
          return;
        }
        countdownRemaining = left;
        onNotify();
      });
    } else {
      countdownTotal = Duration.zero;
      countdownRemaining = Duration.zero;
    }
    onNotify();
  }

  void _clearActivePrompt() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    activeQuestion = null;
    activeChoices = const [];
    countdownRemaining = Duration.zero;
    countdownTotal = Duration.zero;
  }

  void _schedulePrefetch(InteractiveEdgeInfo edge, VideoDetail detail) {
    final fetcher = _streamFetcher;
    if (fetcher == null || edge.isLeaf) return;
    _prefetchCancel?.cancel();
    final cancel = _prefetchCancel = CancelToken();
    final candidateCids = <int>[];
    for (final p in edge.preloadVideos) {
      if (p.cid > 0 && !candidateCids.contains(p.cid)) {
        candidateCids.add(p.cid);
      }
    }
    for (final q in edge.questions) {
      for (final c in InteractiveScriptEngine.filterVisibleChoices(
        q.choices,
        _variables,
      )) {
        if (c.cid > 0 && !candidateCids.contains(c.cid)) {
          candidateCids.add(c.cid);
        }
      }
    }
    final limited = candidateCids.take(3).toList();
    if (limited.isEmpty) return;
    final epoch = _epoch;
    unawaited(() async {
      for (final cid in limited) {
        if (_stale(epoch, cancel) || _prefetchCache.containsKey(cid)) continue;
        try {
          final stream = await fetcher(cid, cancel);
          if (!_stale(epoch, cancel)) {
            if (_prefetchCache.length >= 6) {
              _prefetchCache.remove(_prefetchCache.keys.first);
            }
            _prefetchCache[cid] = stream;
          }
        } catch (_) {
          // Best-effort branch warm-up only; failures surface on real selection.
        }
      }
    }());
  }

  static Duration resolveQuestionTriggerPosition(
    InteractiveQuestion question,
    Duration videoDuration,
  ) {
    if (question.fadeInTime > Duration.zero &&
        (videoDuration <= Duration.zero ||
            question.fadeInTime < videoDuration)) {
      return question.fadeInTime;
    }
    if (question.duration > Duration.zero && videoDuration > question.duration) {
      return videoDuration - question.duration;
    }
    if (videoDuration > const Duration(seconds: 6)) {
      return videoDuration - const Duration(seconds: 5);
    }
    return Duration.zero;
  }

  static InteractiveChoice? _defaultOrFirstChoice(
    List<InteractiveChoice> choices,
  ) {
    for (final c in choices) {
      if (c.isDefault) return c;
    }
    return choices.isEmpty ? null : choices.first;
  }

  static List<InteractiveHiddenVar> _visibleVars(
    Map<String, InteractiveHiddenVar> vars,
  ) => [
    for (final v in vars.values)
      if (v.isShow) v,
  ];

  bool _stale(int epoch, CancelToken token) =>
      _disposed || epoch != _epoch || token.isCancelled;

  static String _friendlyError(Object reason) {
    if (reason is BiliApiException) return reason.message;
    if (reason is FormatException) return reason.message;
    if (reason is DioException) return '互动剧情加载失败，请重试';
    return '互动剧情不可用';
  }
}
