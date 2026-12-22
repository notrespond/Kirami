import 'dart:async';

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/playback_session_controller.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/storage/mini_pip_preferences_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/mini_pip_provider.dart';
import 'package:bilipure/ui/widgets/mini_pip_window.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

class _StubPlaybackService implements BiliPlaybackService {
  _StubPlaybackService(this.client);

  @override
  final BiliDioClient client;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingMiniPipStore extends MiniPipPreferencesStore {
  double? savedWidth;

  @override
  Future<double?> loadWidth() async => null;

  @override
  Future<void> saveWidth(double width) async {
    savedWidth = width;
  }
}

class _FakeDesktopWindow implements DesktopWindow {
  _FakeDesktopWindow(this._bounds);

  Rect _bounds;
  Rect? _savedBounds;
  bool _isFullScreen = false;
  bool _isMaximized = false;
  bool _isAlwaysOnTop = false;
  bool _isFrameless = false;
  bool _isResizable = true;
  Size _minimumSize = const Size(360, 560);
  double _aspectRatio = 0;
  final List<FutureOr<void> Function(WindowEvent)> _listeners = [];

  @override
  bool get enabled => true;

  @override
  bool get isFullScreen => _isFullScreen;

  @override
  bool get isMaximized => _isMaximized;

  @override
  Rect? get bounds => _bounds;

  @override
  bool get isAlwaysOnTop => _isAlwaysOnTop;

  @override
  void setAlwaysOnTop(bool value) => _isAlwaysOnTop = value;

  @override
  bool get isFrameless => _isFrameless;

  @override
  void setFrameless(bool value) => _isFrameless = value;

  @override
  bool get isResizable => _isResizable;

  @override
  void setResizable(bool value) => _isResizable = value;

  @override
  Size get minimumSize => _minimumSize;

  @override
  void setMinimumSize(Size size) => _minimumSize = size;

  @override
  double get aspectRatio => _aspectRatio;

  @override
  void setAspectRatio(double value) => _aspectRatio = value;

  @override
  TitleBarStyle? get titleBarStyle => null;

  @override
  void setTitleBarStyle(TitleBarStyle style) {}

  @override
  void setFullScreen(bool value) {
    _isFullScreen = value;
    if (value) {
      _savedBounds = _bounds;
      _bounds = const Rect.fromLTWH(0, 0, 1920, 1080);
    } else if (_savedBounds != null) {
      _bounds = _savedBounds!;
      _savedBounds = null;
    }
    final event = value
        ? const WindowEnteredFullScreenEvent(windowId: 1)
        : const WindowExitedFullScreenEvent(windowId: 1);
    for (final listener in List.of(_listeners)) {
      listener(event);
    }
  }

  @override
  void maximize() => _isMaximized = true;

  @override
  void unmaximize() => _isMaximized = false;

  @override
  void setBounds(Rect bounds) => _bounds = bounds;

  @override
  ListenerId? addWindowListener(
    FutureOr<void> Function(WindowEvent event) listener,
  ) {
    _listeners.add(listener);
    return null;
  }

  @override
  void removeWindowListener(ListenerId listener) {}

  @override
  void bringToFront() {}
  @override
  void close() {}
  @override
  void drag() {}
  @override
  void minimize() {}
  @override
  void show() {}
  @override
  void toggleMaximize() {}
}

class _FramePlayer implements Player {
  @override
  final PlayerState state = const PlayerState(width: 304, height: 171);

  @override
  final PlayerStream stream = _FramePlayerStream();

  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FramePlayerStream implements PlayerStream {
  @override
  Stream<int?> get width => const Stream<int?>.empty();

  @override
  Stream<int?> get height => const Stream<int?>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FrameVideoController implements VideoController {
  _FrameVideoController() : player = _FramePlayer();

  @override
  final Player player;

  @override
  final ValueNotifier<PlatformVideoController?> notifier =
      ValueNotifier<PlatformVideoController?>(null);

  @override
  final ValueNotifier<int?> id = ValueNotifier<int?>(null);

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);

  @override
  final ValueNotifier<int?> renderedTextureId = ValueNotifier<int?>(null);

  @override
  Future<void> setSize({int? width, int? height}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVideoSession extends PlayerSession {
  _FakeVideoSession(BiliPlaybackService service) : super(service: service);

  int enterPipCalls = 0;
  int exitPipCalls = 0;
  int closeCalls = 0;
  int togglePlayCalls = 0;
  int toggleMuteCalls = 0;
  bool? lastAudioOnly;
  VideoController? controller;

  @override
  VideoController? get videoController => controller;

  void notifyFrameState() => notifyListeners();

  @override
  Future<void> enterPipMode() async {
    enterPipCalls++;
  }

  @override
  Future<void> exitPipMode() async {
    exitPipCalls++;
  }

  @override
  Future<void> closeAndRelease() async {
    closeCalls++;
  }

  @override
  Future<void> setAudioOnly(bool value) async {
    lastAudioOnly = value;
  }

  @override
  Future<void> togglePlay() async {
    togglePlayCalls++;
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<bool> toggleMute() async {
    toggleMuteCalls++;
    muted = !muted;
    notifyListeners();
    return muted;
  }
}

class _FakeLiveSession extends LiveSession {
  _FakeLiveSession(BiliLiveService service) : super(service: service);

  int closeCalls = 0;
  int togglePlayCalls = 0;

  @override
  Future<void> enterPipMode() async {}

  @override
  Future<void> exitPipMode() async {}

  @override
  Future<void> closeAndRelease() async {
    closeCalls++;
  }

  @override
  Future<void> setAudioOnly(bool value) async {}

  @override
  Future<void> togglePlay() async {
    togglePlayCalls++;
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<bool> toggleMute() async => muted;
}

const _video = VideoDetail(
  aid: 1,
  bvid: 'BV1PIP000001',
  title: '小窗测试视频',
  tid: 21,
  cid: 2,
  duration: Duration(minutes: 4, seconds: 20),
  pic: '',
  ownerName: 'UP',
  ownerFace: '',
  description: '',
  viewCount: 0,
  danmakuCount: 0,
  pages: [],
);

const _liveRoom = LiveRoom(
  roomId: 1001,
  uid: 42,
  title: '小窗测试直播',
  coverUrl: '',
  ownerName: 'UP',
  ownerFace: '',
  areaName: '测试',
  parentAreaName: '测试',
  areaId: 1,
  parentAreaId: 1,
  online: 100,
  live: true,
);

class _PipHost extends ConsumerWidget {
  const _PipHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinned = ref.watch(miniPipProvider.select((state) => state.pinned));
    if (pinned) return const MiniPipPinnedWindow();
    return const Stack(children: [Positioned.fill(child: MiniPipWindow())]);
  }
}

class _PipHarness {
  _PipHarness({
    required this.container,
    required this.session,
    required this.desktop,
    required this.store,
  });

  final ProviderContainer container;
  final _FakeVideoSession session;
  final _FakeDesktopWindow desktop;
  final _RecordingMiniPipStore store;

  PlaybackSessionController get playback =>
      container.read(playbackSessionProvider);

  MiniPipState get mini => container.read(miniPipProvider);
}

Future<_PipHarness> _pumpPip(
  WidgetTester tester, {
  Size size = const Size(800, 500),
  Widget home = const _PipHost(),
  bool useRouter = false,
  void Function(_FakeVideoSession session)? configure,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final client = BiliDioClient(cookies: CookieService(CookieJar()));
  final desktop = _FakeDesktopWindow(const Rect.fromLTWH(100, 80, 1120, 720));
  final store = _RecordingMiniPipStore();
  final container = ProviderContainer(
    overrides: [
      desktopWindowProvider.overrideWithValue(desktop),
      miniPipPreferencesStoreProvider.overrideWithValue(store),
      initialMiniPipWidthProvider.overrideWithValue(304),
    ],
  );
  addTearDown(() {
    container.dispose();
    client.close();
  });
  final session = _FakeVideoSession(_StubPlaybackService(client))
    ..video = _video
    ..duration = const Duration(minutes: 4, seconds: 20)
    ..positionNotifier.value = const Duration(minutes: 1, seconds: 19)
    ..playing = true
    ..volume = 80
    ..muted = false;
  configure?.call(session);
  addTearDown(session.dispose);
  final playback = container.read(playbackSessionProvider);
  playback.registerVideoSession(
    session,
    bvid: _video.bvid,
    cid: 2,
    title: _video.title,
  );
  await playback.enterVideoPip(title: _video.title);
  if (useRouter) {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(body: home),
        ),
        GoRoute(
          path: '/player',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('PLAYER_PAGE'))),
        ),
        GoRoute(
          path: '/live/:roomId',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('LIVE_PAGE'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData.dark(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
  } else {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: home),
        ),
      ),
    );
  }
  await tester.pump();
  return _PipHarness(
    container: container,
    session: session,
    desktop: desktop,
    store: store,
  );
}

AnimatedOpacity _hoverOpacity(WidgetTester tester) {
  return tester.widget<AnimatedOpacity>(
    find
        .ancestor(
          of: find.byKey(const Key('mini-pip-play')),
          matching: find.byType(AnimatedOpacity),
        )
        .first,
  );
}

Future<TestGesture> _hoverAt(WidgetTester tester, Offset position) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1, 1));
  addTearDown(mouse.removePointer);
  await mouse.moveTo(position);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 170));
  return mouse;
}

void main() {
  testWidgets('mini-PiP is clean 16:9 cover-first with hover controls', (
    tester,
  ) async {
    final harness = await _pumpPip(tester);
    final window = find.byKey(const Key('mini-pip-window'));
    expect(window, findsOneWidget);
    final rect = tester.getRect(window);
    expect(rect.width, 304);
    expect(rect.height, closeTo(304 * 9 / 16, 0.01));
    expect(rect.left, closeTo(800 - 16 - 304, 0.01));
    expect(rect.top, closeTo(500 - 16 - 304 * 9 / 16, 0.01));

    // No valid frame yet: cover fallback, never an empty black box.
    expect(find.byKey(const Key('mini-pip-video')), findsNothing);
    expect(find.byIcon(Icons.movie_rounded), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-progress')), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-time')), findsOneWidget);
    final time = tester.widget<Text>(find.byKey(const Key('mini-pip-time')));
    expect(time.data, '01:19 / 04:20');
    expect(
      time.style?.fontFeatures?.contains(const FontFeature.tabularFigures()),
      isTrue,
    );
    expect(find.byKey(const Key('mini-pip-live-dot')), findsNothing);

    // M3E constraints inside the window.
    expect(
      find.descendant(of: window, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.descendant(of: window, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: window, matching: find.byType(InkWell)),
      findsNothing,
    );
    for (final text in tester.widgetList<Text>(
      find.descendant(of: window, matching: find.byType(Text)),
    )) {
      final weight = text.style?.fontWeight;
      if (weight != null) {
        expect(weight.value, lessThanOrEqualTo(FontWeight.w600.value));
      }
    }

    expect(_hoverOpacity(tester).opacity, 0);
    final mouse = await _hoverAt(tester, rect.center);
    expect(_hoverOpacity(tester).opacity, 1);
    expect(find.byKey(const Key('mini-pip-collapse')), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-pin')), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-return')), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-close')), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-play')), findsOneWidget);
    expect(find.byKey(const Key('mini-pip-mute')), findsOneWidget);

    await tester.tap(find.byKey(const Key('mini-pip-play')));
    await tester.pump();
    expect(harness.session.togglePlayCalls, 1);
    expect(harness.session.playing, isFalse);
    await tester.tap(find.byKey(const Key('mini-pip-mute')));
    await tester.pump();
    expect(harness.session.toggleMuteCalls, 1);
    expect(harness.session.muted, isTrue);

    // Leaving hides the overlay again without restarting playback.
    await mouse.moveTo(const Offset(2, 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    expect(_hoverOpacity(tester).opacity, 0);
    expect(harness.playback.pipActive, isTrue);
    expect(harness.session.playing, isFalse);
  });

  testWidgets('mini-PiP drags smoothly and snaps to the nearest corner', (
    tester,
  ) async {
    await _pumpPip(tester);
    final window = find.byKey(const Key('mini-pip-window'));
    final initial = tester.getRect(window);
    await tester.dragFrom(
      initial.topLeft + const Offset(28, 26),
      const Offset(-260, -180),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    final snapped = tester.getRect(find.byKey(const Key('mini-pip-window')));
    expect(snapped.left, closeTo(16, 0.5));
    expect(snapped.top, closeTo(16, 0.5));
    expect(snapped.width, 304);

    await tester.dragFrom(
      snapped.topLeft + const Offset(28, 26),
      const Offset(600, 400),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    final bottomRight = tester.getRect(
      find.byKey(const Key('mini-pip-window')),
    );
    expect(bottomRight.right, closeTo(800 - 16, 0.5));
    expect(bottomRight.bottom, closeTo(500 - 16, 0.5));
  });

  testWidgets('mini-PiP collapses to audio capsule and restores window', (
    tester,
  ) async {
    final harness = await _pumpPip(tester);
    final initial = tester.getRect(find.byKey(const Key('mini-pip-window')));
    await _hoverAt(tester, initial.center);
    await tester.tap(find.byKey(const Key('mini-pip-collapse')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(harness.session.lastAudioOnly, isTrue);
    expect(harness.mini.capsule, isTrue);
    expect(find.byKey(const Key('mini-pip-capsule')), findsOneWidget);
    final capsule = tester.getRect(find.byKey(const Key('mini-pip-window')));
    expect(capsule.width, 210);
    expect(capsule.height, 44);
    expect(find.byKey(const Key('mini-pip-video')), findsNothing);

    await tester.tap(find.byKey(const Key('mini-pip-capsule-expand')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(harness.session.lastAudioOnly, isFalse);
    expect(harness.mini.capsule, isFalse);
    final restored = tester.getRect(find.byKey(const Key('mini-pip-window')));
    expect(restored.width, 304);
    expect(restored.height, closeTo(304 * 9 / 16, 0.01));
  });

  testWidgets('mini-PiP corner resize keeps 16:9, clamps width and persists', (
    tester,
  ) async {
    final harness = await _pumpPip(tester);
    final initial = tester.getRect(find.byKey(const Key('mini-pip-window')));
    await _hoverAt(tester, initial.center);
    final handle = find.byKey(const Key('mini-pip-resize'));
    expect(handle, findsOneWidget);
    await tester.drag(handle, const Offset(-90, -50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    final resized = tester.getRect(find.byKey(const Key('mini-pip-window')));
    expect(resized.width, greaterThan(304));
    expect(resized.width, lessThanOrEqualTo(MiniPipState.maxWidth));
    expect(resized.height, closeTo(resized.width * 9 / 16, 0.01));
    // Bottom-right snapped corner stays anchored while resizing.
    expect(resized.right, closeTo(800 - 16, 0.5));
    expect(resized.bottom, closeTo(500 - 16, 0.5));

    await tester.drag(handle, const Offset(-900, -500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    final maxed = tester.getRect(find.byKey(const Key('mini-pip-window')));
    expect(maxed.width, closeTo(MiniPipState.maxWidth, 0.5));
    expect(maxed.height, closeTo(MiniPipState.maxWidth * 9 / 16, 0.01));

    await tester.pump(const Duration(milliseconds: 340));
    expect(harness.store.savedWidth, closeTo(MiniPipState.maxWidth, 0.5));
  });

  testWidgets('mini-PiP return button restores the player route', (
    tester,
  ) async {
    final harness = await _pumpPip(tester, useRouter: true);
    final rect = tester.getRect(find.byKey(const Key('mini-pip-window')));
    await _hoverAt(tester, rect.center);
    await tester.tap(find.byKey(const Key('mini-pip-return')));
    await tester.pumpAndSettle();
    expect(find.text('PLAYER_PAGE'), findsOneWidget);
    expect(harness.mini.visible, isFalse);
    expect(harness.playback.pipActive, isFalse);
    expect(harness.playback.hasSession, isTrue);
    expect(harness.session.closeCalls, 0);
  });

  testWidgets('mini-PiP close button stops and clears the session', (
    tester,
  ) async {
    final harness = await _pumpPip(tester);
    final rect = tester.getRect(find.byKey(const Key('mini-pip-window')));
    await _hoverAt(tester, rect.center);
    await tester.tap(find.byKey(const Key('mini-pip-close')));
    await tester.pump();
    await tester.pump();
    expect(harness.session.closeCalls, 1);
    expect(harness.playback.hasSession, isFalse);
    expect(harness.playback.pipActive, isFalse);
    expect(harness.mini.visible, isFalse);
    expect(find.byKey(const Key('mini-pip-window')), findsNothing);
  });

  testWidgets('pinned desktop mini window toggles and restores geometry', (
    tester,
  ) async {
    final harness = await _pumpPip(tester);
    final rect = tester.getRect(find.byKey(const Key('mini-pip-window')));
    final mouse = await _hoverAt(tester, rect.center);
    await tester.tap(find.byKey(const Key('mini-pip-pin')));
    await tester.pump();
    expect(harness.mini.pinned, isTrue);
    expect(harness.desktop.isAlwaysOnTop, isTrue);
    expect(harness.desktop.isFrameless, isTrue);
    expect(harness.desktop.bounds!.width, 304);
    expect(harness.desktop.bounds!.height, closeTo(304 * 9 / 16, 0.01));
    expect(find.byKey(const Key('mini-pip-pinned')), findsOneWidget);

    await mouse.moveTo(const Offset(220, 160));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    await tester.tap(find.byKey(const Key('mini-pip-pin')));
    await tester.pump();
    expect(harness.mini.pinned, isFalse);
    expect(harness.desktop.isAlwaysOnTop, isFalse);
    expect(harness.desktop.isFrameless, isFalse);
    expect(harness.desktop.bounds, const Rect.fromLTWH(100, 80, 1120, 720));
    expect(find.byKey(const Key('mini-pip-window')), findsOneWidget);
  });

  testWidgets('live mini-PiP hides progress bar and shows only a live dot', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final desktop = _FakeDesktopWindow(const Rect.fromLTWH(100, 80, 1120, 720));
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        miniPipPreferencesStoreProvider.overrideWithValue(
          _RecordingMiniPipStore(),
        ),
        initialMiniPipWidthProvider.overrideWithValue(304),
      ],
    );
    addTearDown(() {
      container.dispose();
      client.close();
    });
    final session = _FakeLiveSession(BiliLiveService(client))
      ..room = _liveRoom
      ..info = const LivePlayInfo(
        roomId: 1001,
        liveStatus: 1,
        areaId: 1,
        parentAreaId: 1,
        sources: [],
      )
      ..playing = true;
    addTearDown(session.dispose);
    final playback = container.read(playbackSessionProvider);
    playback.registerLiveSession(session, roomId: 1001, room: _liveRoom);
    await playback.enterLivePip(room: _liveRoom);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const Scaffold(body: _PipHost()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('mini-pip-progress')), findsNothing);
    expect(find.byKey(const Key('mini-pip-time')), findsNothing);
    expect(find.byKey(const Key('mini-pip-live-dot')), findsOneWidget);
    final window = tester.getRect(find.byKey(const Key('mini-pip-window')));
    await _hoverAt(tester, window.center);
    await tester.tap(find.byKey(const Key('mini-pip-play')));
    await tester.pump();
    expect(session.togglePlayCalls, 1);
    expect(playback.restoreLocation, '/live/1001');
  });

  testWidgets(
    'mini-PiP cover stays until the current texture frame is rendered',
    (tester) async {
      final controller = _FrameVideoController();
      final harness = await _pumpPip(
        tester,
        configure: (session) {
          session
            ..ready = true
            ..firstFrameReady = true
            ..controller = controller;
        },
      );

      // New texture is bound, but only the previous texture ID has rendered.
      controller.id.value = 202;
      controller.rect.value = const Rect.fromLTWH(0, 0, 304, 171);
      controller.renderedTextureId.value = 101;
      harness.session.notifyFrameState();
      await tester.pump();

      expect(find.byKey(const Key('mini-pip-video')), findsNothing);
      expect(find.byIcon(Icons.movie_rounded), findsOneWidget);

      // A stale frame event still belonging to the old texture must not
      // withdraw the cover for the new texture.
      controller.renderedTextureId.value = 101;
      harness.session.notifyFrameState();
      await tester.pump();
      expect(find.byKey(const Key('mini-pip-video')), findsNothing);

      controller.renderedTextureId.value = 202;
      harness.session.notifyFrameState();
      await tester.pump();
      expect(find.byKey(const Key('mini-pip-video')), findsOneWidget);
      expect(find.byIcon(Icons.movie_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
