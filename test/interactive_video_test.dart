import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/interactive_script_engine.dart';
import 'package:bilipure/core/player/interactive_session_controller.dart';
import 'package:bilipure/models/interactive_video.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/ui/widgets/interactive_overlay.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeInteractiveService extends BiliPlaybackService {
  _FakeInteractiveService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  int graphVersion = 100;
  bool trigger99003Once = false;
  final List<int> requestedEdgeIds = [];
  final List<int> fetchedCids = [];

  @override
  Future<InteractivePlayerMeta> fetchPlayerInteractionMeta(
    String bvid, {
    required int cid,
    int aid = 0,
    CancelToken? cancelToken,
  }) async {
    return InteractivePlayerMeta(graphVersion: graphVersion);
  }

  @override
  Future<InteractiveEdgeInfo> fetchSteinEdgeInfo({
    required String bvid,
    int aid = 0,
    required int graphVersion,
    int edgeId = 0,
    CancelToken? cancelToken,
  }) async {
    requestedEdgeIds.add(edgeId);
    if (trigger99003Once && edgeId == 202) {
      trigger99003Once = false;
      this.graphVersion = 101;
      throw BiliApiException(99003, '剧情图已更新');
    }
    if (edgeId == 0 || edgeId == 100) {
      return InteractiveEdgeInfo.fromJson({
        'title': '序章 · 抉择入口',
        'edge_id': 100,
        'is_leaf': 0,
        'story_list': [
          {
            'node_id': 1,
            'edge_id': 100,
            'title': '序章 · 抉择入口',
            'cid': 5001,
            'start_pos': 0,
            'cursor': 0,
            'is_current': 1,
          },
        ],
        'hidden_vars': [
          {
            'id': 'v-aff',
            'id_v2': r'$aff',
            'name': '好感度',
            'type': 1,
            'value': 1,
            'is_show': 1,
            'skip_overwrite': 1,
          },
        ],
        'preload': {
          'video': [
            {'aid': 9001, 'cid': 5002, 'edge_id': 201},
          ],
        },
        'edges': {
          'dimension': {'width': 1920, 'height': 1080, 'rotate': 0},
          'questions': [
            {
              'id': 1,
              'type': 1,
              'title': '你要走向哪一边？',
              'duration': 200,
              'pause_video': 1,
              'fade_in_time': 4000,
              'choices': [
                {
                  'id': 11,
                  'question_id': 1,
                  'edge_id': 201,
                  'cid': 5002,
                  'option': '前往左侧走廊',
                  'native_action': r'$aff = $aff + 2',
                  'is_default': 1,
                },
                {
                  'id': 12,
                  'question_id': 1,
                  'edge_id': 202,
                  'cid': 5003,
                  'option': '隐藏通道',
                  'condition': r'$aff >= 5',
                },
              ],
            },
          ],
        },
      });
    }
    if (edgeId == 201) {
      return InteractiveEdgeInfo.fromJson({
        'title': '左侧走廊结局',
        'edge_id': 201,
        'is_leaf': 1,
        'story_list': [
          {
            'node_id': 1,
            'edge_id': 100,
            'title': '序章 · 抉择入口',
            'cid': 5001,
            'cursor': 0,
          },
          {
            'node_id': 2,
            'edge_id': 201,
            'title': '左侧走廊结局',
            'cid': 5002,
            'start_pos': 1500,
            'cursor': 1,
            'is_current': 1,
          },
        ],
        'hidden_vars': [
          {
            'id': 'v-aff',
            'id_v2': r'$aff',
            'name': '好感度',
            'type': 1,
            'value': 1,
            'is_show': 1,
            'skip_overwrite': 1,
          },
        ],
        'edges': {
          'dimension': {'width': 1920, 'height': 1080, 'rotate': 0},
          'questions': [],
        },
      });
    }
    return InteractiveEdgeInfo.fromJson({
      'title': '隐藏结局',
      'edge_id': edgeId,
      'is_leaf': 1,
      'story_list': [
        {
          'node_id': 1,
          'edge_id': 100,
          'title': '序章 · 抉择入口',
          'cid': 5001,
          'cursor': 0,
        },
        {
          'node_id': 3,
          'edge_id': edgeId,
          'title': '隐藏结局',
          'cid': 5003,
          'cursor': 1,
          'is_current': 1,
        },
      ],
      'edges': {'dimension': {'width': 1920, 'height': 1080}},
    });
  }

  Future<PlaybackStreamInfo> fakeFetchStream(
    int cid,
    CancelToken cancelToken,
  ) async {
    fetchedCids.add(cid);
    return PlaybackStreamInfo(
      quality: 80,
      qualities: const [QualityOption(qn: 80, label: '1080P')],
      videos: [
        DashVideoStream(
          id: 80,
          baseUrl: 'https://example.com/$cid.m4s',
          backupUrls: const [],
          bandwidth: 1000000,
          width: 1920,
          height: 1080,
          frameRate: '30',
          codecs: 'avc1',
        ),
      ],
      audios: const [
        DashAudioStream(
          id: 30280,
          baseUrl: 'https://example.com/audio.m4s',
          backupUrls: [],
          bandwidth: 192000,
          codecs: 'mp4a',
        ),
      ],
    );
  }
}

VideoDetail _interactiveDetail() => VideoDetail.fromJson({
  'aid': 9001,
  'bvid': 'BV1Interactive1',
  'title': '互动测试作品',
  'tid': 1,
  'cid': 5001,
  'duration': 20,
  'rights': {'is_stein_gate': 1},
  'pages': [
    {'cid': 5001, 'page': 1, 'part': 'P1', 'duration': 20},
  ],
});

void main() {
  test('VideoDetail parses rights.is_stein_gate and keeps normal videos non-interactive', () {
    final stein = _interactiveDetail();
    expect(stein.isInteractive, isTrue);

    final regular = VideoDetail.fromJson({
      'aid': 1,
      'bvid': 'BV1Regular1',
      'title': '普通视频',
      'tid': 1,
      'cid': 10,
      'duration': 60,
    });
    expect(regular.isInteractive, isFalse);
  });

  test('InteractiveScriptEngine merges skip_overwrite vars, evaluates conditions, and executes native_action', () {
    final vars = InteractiveScriptEngine.mergeVariables(const {}, [
      const InteractiveHiddenVar(
        id: 'v-1',
        idV2: r'$score',
        name: '好感度',
        type: 1,
        value: 2,
        isShow: true,
        skipOverwrite: true,
      ),
    ]);
    expect(InteractiveScriptEngine.evaluateCondition(r'$score >= 2', vars), isTrue);
    expect(InteractiveScriptEngine.evaluateCondition(r'$score >= 5', vars), isFalse);
    expect(
      InteractiveScriptEngine.evaluateCondition(r'!($score < 2) && (1 + 1 == 2)', vars),
      isTrue,
    );

    final updated = InteractiveScriptEngine.applyNativeAction(
      r'$score = $score + 3; $bonus += 4',
      vars,
    );
    expect(updated[r'$score']!.value, 5);
    expect(updated[r'$bonus']!.value, 4);

    // skip_overwrite keeps local runtime value 5 instead of server default 2.
    final merged = InteractiveScriptEngine.mergeVariables(updated, [
      const InteractiveHiddenVar(
        id: 'v-1',
        idV2: r'$score',
        name: '好感度',
        type: 1,
        value: 2,
        isShow: true,
        skipOverwrite: true,
      ),
    ]);
    expect(merged[r'$score']!.value, 5);
  });

  test('InteractiveSessionController drives branching, prefetch cache hit, countdown timeout, backtrack, restart, and 99003 recovery', () async {
    final service = _FakeInteractiveService();
    var pauseCount = 0;
    final openedNodes = <({int cid, Duration start, String title})>[];

    final controller = InteractiveSessionController(
      service: service,
      onNotify: () {},
      onPauseVideo: () async {
        pauseCount++;
      },
    );

    final init = await controller.initialize(
      detail: _interactiveDetail(),
      seedCid: 5001,
      streamFetcher: service.fakeFetchStream,
      nodeOpener: ({
        required int cid,
        required PlaybackStreamInfo stream,
        required Duration startPosition,
        required String edgeTitle,
        required bool isBranchSwitch,
      }) async {
        openedNodes.add((cid: cid, start: startPosition, title: edgeTitle));
      },
      cancelToken: CancelToken(),
    );

    expect(init, isNotNull);
    expect(init!.cid, 5001);
    expect(controller.isInteractive, isTrue);
    expect(controller.visibleVariables.single.formattedValue, '1');

    // Allow background branch prefetch of cid 5002 to complete.
    await Future<void>.delayed(Duration.zero);
    expect(service.fetchedCids, contains(5002));
    final preChoiceFetchCount = service.fetchedCids.length;

    // Advancing past fadeInTime (4s) pauses once and activates filtered choices.
    controller.onPositionUpdate(
      const Duration(seconds: 4),
      const Duration(seconds: 20),
    );
    expect(pauseCount, 1);
    expect(controller.activeQuestion?.title, '你要走向哪一边？');
    // Choice 12 (`$aff >= 5`) is filtered out because initial `$aff == 1`.
    expect(controller.activeChoices.map((c) => c.id), [11]);

    // Waiting out the 200ms countdown selects default choice (edge 201, cid 5002).
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(controller.currentEdge?.edgeId, 201);
    // Reused prefetched stream without extra fetchPlaybackByCid call.
    expect(service.fetchedCids.length, preChoiceFetchCount);
    expect(openedNodes.last.cid, 5002);
    expect(openedNodes.last.start, const Duration(milliseconds: 1500));
    // native_action `$aff = $aff + 2` preserved past skip_overwrite -> 3.
    expect(controller.visibleVariables.single.formattedValue, '3');

    // Completing leaf node enters ending state.
    controller.onPlaybackCompleted(const Duration(seconds: 15));
    expect(controller.hasEnded, isTrue);
    expect(controller.canBacktrack, isTrue);

    // Backtracking jumps back to root node (100).
    await controller.jumpToStoryNode(controller.storyList.first);
    expect(controller.currentEdge?.edgeId, 100);
    expect(controller.hasEnded, isFalse);

    // Triggering 99003 refreshes graphVersion from 100 -> 101 and restarts at root.
    service.trigger99003Once = true;
    await controller.selectChoice(
      const InteractiveChoice(
        id: 12,
        questionId: 1,
        edgeId: 202,
        cid: 5003,
        option: '触发旧图重连',
      ),
    );
    expect(service.graphVersion, 101);
    expect(controller.interactiveError, contains('剧情图已更新'));
    expect(controller.currentEdge?.edgeId, 100);

    await controller.restartStory();
    expect(controller.visibleVariables.single.formattedValue, '1');
    controller.dispose();
  });

  testWidgets('InteractiveStageOverlay renders bottom M3E pills, positioned (x, y) capsules, HUD vars, and ending bar', (
    tester,
  ) async {
    InteractiveChoice? tapped;
    var backtracked = false;
    var restarted = false;

    const baseEdge = InteractiveEdgeInfo(
      title: '分岔口',
      edgeId: 100,
      isLeaf: false,
      noBacktracking: false,
      noEvaluation: false,
      dimension: Size(1920, 1080),
      questions: [],
      storyList: [],
      hiddenVars: [],
      preloadVideos: [],
    );

    const vars = [
      InteractiveHiddenVar(
        id: 'v-aff',
        idV2: r'$aff',
        name: '好感度',
        type: 1,
        value: 7,
        isShow: true,
      ),
    ];

    // 1. Default bottom M3E floating capsule mode (no coordinates).
    const bottomChoices = [
      InteractiveChoice(
        id: 1,
        questionId: 1,
        edgeId: 201,
        cid: 5002,
        option: '继续前行',
        isDefault: true,
      ),
      InteractiveChoice(
        id: 2,
        questionId: 1,
        edgeId: 202,
        cid: 5003,
        option: '原地等待',
      ),
    ];
    const bottomQuestion = InteractiveQuestion(
      id: 1,
      type: 1,
      title: '下一步怎么做？',
      duration: Duration(seconds: 8),
      fadeInTime: Duration.zero,
      fadeOutTime: Duration.zero,
      pauseVideo: false,
      choices: bottomChoices,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 960,
            height: 540,
            child: Stack(
              children: [
                InteractiveStageOverlay(
                  edge: baseEdge,
                  question: bottomQuestion,
                  choices: bottomChoices,
                  visibleVars: vars,
                  isEnded: false,
                  canBacktrack: true,
                  switching: false,
                  countdownRemaining: const Duration(seconds: 5),
                  countdownTotal: const Duration(seconds: 8),
                  interactiveError: null,
                  controlsVisible: true,
                  isFullscreen: false,
                  onSelectChoice: (c) => tapped = c,
                  onBacktrack: () => backtracked = true,
                  onRestart: () => restarted = true,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('interactive-bottom-layout')), findsOneWidget);
    expect(find.text('好感度'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('下一步怎么做？'), findsOneWidget);
    expect(find.text('5s'), findsOneWidget);
    expect(find.text('默认'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    await tester.tap(find.byKey(const Key('interactive-choice-1')));
    await tester.pump();
    expect(tapped?.id, 1);

    // 2. Positioned `(x, y)` coordinate mode on responsive stage bounds.
    tapped = null;
    const positionedChoices = [
      InteractiveChoice(
        id: 3,
        questionId: 2,
        edgeId: 301,
        cid: 6001,
        option: '左门',
        x: 420,
        y: 420,
      ),
      InteractiveChoice(
        id: 4,
        questionId: 2,
        edgeId: 302,
        cid: 6002,
        option: '右窗',
        x: 1480,
        y: 420,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 480,
            height: 270,
            child: Stack(
              children: [
                InteractiveStageOverlay(
                  edge: baseEdge,
                  question: const InteractiveQuestion(
                    id: 2,
                    type: 1,
                    title: '',
                    duration: Duration.zero,
                    fadeInTime: Duration.zero,
                    fadeOutTime: Duration.zero,
                    pauseVideo: true,
                    choices: positionedChoices,
                  ),
                  choices: positionedChoices,
                  visibleVars: const [],
                  isEnded: false,
                  canBacktrack: true,
                  switching: false,
                  countdownRemaining: Duration.zero,
                  countdownTotal: Duration.zero,
                  interactiveError: null,
                  controlsVisible: false,
                  isFullscreen: false,
                  onSelectChoice: (c) => tapped = c,
                  onBacktrack: () => backtracked = true,
                  onRestart: () => restarted = true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('interactive-positioned-layout')), findsOneWidget);
    await tester.tap(find.byKey(const Key('interactive-choice-4')));
    await tester.pump();
    expect(tapped?.id, 4);

    // 3. Leaf ending bar with backtrack & restart controls.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 960,
            height: 540,
            child: Stack(
              children: [
                InteractiveStageOverlay(
                  edge: const InteractiveEdgeInfo(
                    title: '真结局 · 黎明',
                    edgeId: 999,
                    isLeaf: true,
                    noBacktracking: false,
                    noEvaluation: false,
                    dimension: Size(1920, 1080),
                    questions: [],
                    storyList: [],
                    hiddenVars: [],
                    preloadVideos: [],
                  ),
                  question: null,
                  choices: const [],
                  visibleVars: const [],
                  isEnded: true,
                  canBacktrack: true,
                  switching: false,
                  countdownRemaining: Duration.zero,
                  countdownTotal: Duration.zero,
                  interactiveError: null,
                  controlsVisible: false,
                  isFullscreen: false,
                  onSelectChoice: (_) {},
                  onBacktrack: () => backtracked = true,
                  onRestart: () => restarted = true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('interactive-ending-bar')), findsOneWidget);
    expect(find.text('已抵达结局 · 真结局 · 黎明'), findsOneWidget);
    await tester.tap(find.byKey(const Key('interactive-ending-back-btn')));
    await tester.tap(find.byKey(const Key('interactive-ending-restart-btn')));
    expect(backtracked, isTrue);
    expect(restarted, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('InteractiveSessionController dismisses active question & cancels countdown on backward scrub', () async {
    final service = _FakeInteractiveService();
    var pauseCount = 0;
    final openedNodes = <int>[];
    final controller = InteractiveSessionController(
      service: service,
      onNotify: () {},
      onPauseVideo: () async => pauseCount++,
    );

    await controller.initialize(
      detail: _interactiveDetail(),
      seedCid: 5001,
      streamFetcher: service.fakeFetchStream,
      nodeOpener: ({
        required int cid,
        required PlaybackStreamInfo stream,
        required Duration startPosition,
        required String edgeTitle,
        required bool isBranchSwitch,
      }) async => openedNodes.add(cid),
      cancelToken: CancelToken(),
    );

    // Scrub forward past fadeInTime (4s) -> activates question + starts 200ms countdown.
    controller.onPositionUpdate(
      const Duration(seconds: 4, milliseconds: 500),
      const Duration(seconds: 20),
    );
    expect(controller.activeQuestion?.id, 1);
    expect(pauseCount, 1);

    // Scrub backward before trigger window (4s - 250ms) -> dismisses prompt and cancels timer.
    controller.onPositionUpdate(
      const Duration(seconds: 2),
      const Duration(seconds: 20),
    );
    expect(controller.activeQuestion, isNull);
    expect(controller.activeChoices, isEmpty);

    // Wait past the original 200ms countdown -> must NOT auto-switch branch.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(openedNodes, isEmpty);
    expect(controller.currentEdge?.edgeId, 100);

    // Play forward past 4s again -> re-triggers the question cleanly.
    controller.onPositionUpdate(
      const Duration(seconds: 4, milliseconds: 100),
      const Duration(seconds: 20),
    );
    expect(controller.activeQuestion?.id, 1);
    expect(pauseCount, 2);

    controller.dispose();
  });

  testWidgets('InteractiveStageOverlay keeps choices clear above bottom player dock when controlsVisible', (
    tester,
  ) async {
    const baseEdge = InteractiveEdgeInfo(
      title: '测试分岔',
      edgeId: 100,
      isLeaf: false,
      noBacktracking: false,
      noEvaluation: false,
      dimension: Size(1920, 1080),
      questions: [],
      storyList: [],
      hiddenVars: [],
      preloadVideos: [],
    );
    const choices = [
      InteractiveChoice(
        id: 1,
        questionId: 1,
        edgeId: 201,
        cid: 5002,
        option: 'A 朝这打',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 960,
            height: 540,
            child: Stack(
              children: [
                InteractiveStageOverlay(
                  edge: baseEdge,
                  question: const InteractiveQuestion(
                    id: 1,
                    type: 1,
                    title: '',
                    duration: Duration.zero,
                    fadeInTime: Duration.zero,
                    fadeOutTime: Duration.zero,
                    pauseVideo: true,
                    choices: choices,
                  ),
                  choices: choices,
                  visibleVars: const [],
                  isEnded: false,
                  canBacktrack: false,
                  switching: false,
                  countdownRemaining: Duration.zero,
                  countdownTotal: Duration.zero,
                  interactiveError: null,
                  controlsVisible: true,
                  isFullscreen: false,
                  onSelectChoice: (_) {},
                  onBacktrack: () {},
                  onRestart: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final bottomEdge = tester.getBottomLeft(
      find.byKey(const Key('interactive-choice-1')),
    );
    // Stage height is 540, FloatingGlassPlayerDock reaches ~122px from bottom.
    expect(bottomEdge.dy, lessThanOrEqualTo(540 - 128));
  });
}
