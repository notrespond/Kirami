import 'dart:async';
import 'dart:io';
import 'dart:ui' show Rect, Size;

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/playback_session_controller.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/storage/mini_pip_preferences_store.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/mini_pip_provider.dart';
import 'package:bilipure/providers/player_providers.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

class _MemorySettingsStore extends SettingsStore {
  AppSettings _value = const AppSettings();

  @override
  Future<AppSettings> load() async => _value;

  @override
  Future<void> save(AppSettings settings) async {
    _value = settings;
  }
}

class _EngineNativePlayer implements NativePlayer {
  final List<List<String>> commands = [];

  @override
  final List<Future<void> Function()> release = [];

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    commands.add(List<String>.of(args));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EnginePlayer implements Player {
  _EnginePlayer(this._native);

  final _EngineNativePlayer _native;

  @override
  PlatformPlayer? get platform => _native;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPlaybackService implements BiliPlaybackService {
  _StubPlaybackService(this.client);

  @override
  final BiliDioClient client;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

class _RecordingMiniPipStore extends MiniPipPreferencesStore {
  double? savedWidth;
  int saveCalls = 0;

  @override
  Future<double?> loadWidth() async => null;

  @override
  Future<void> saveWidth(double width) async {
    savedWidth = width;
    saveCalls++;
  }
}

class _FakeDesktopWindow implements DesktopWindow {
  _FakeDesktopWindow(this._bounds);

  final List<String> log = [];
  final List<FutureOr<void> Function(WindowEvent)> _listeners = [];
  Rect _bounds;
  Rect? _savedBounds;
  bool _isFullScreen = false;
  bool _isMaximized = false;
  bool _isAlwaysOnTop = false;
  bool _isFrameless = false;
  bool _isResizable = true;
  Size _minimumSize = const Size(360, 560);
  double _aspectRatio = 0;
  TitleBarStyle? _titleBarStyle = TitleBarStyle.hidden;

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
  void setAlwaysOnTop(bool value) {
    _isAlwaysOnTop = value;
    log.add('alwaysOnTop:$value');
  }

  @override
  bool get isFrameless => _isFrameless;

  @override
  void setFrameless(bool value) {
    _isFrameless = value;
    log.add('frameless:$value');
  }

  @override
  bool get isResizable => _isResizable;

  @override
  void setResizable(bool value) {
    _isResizable = value;
    log.add('resizable:$value');
  }

  @override
  Size get minimumSize => _minimumSize;

  @override
  void setMinimumSize(Size size) {
    _minimumSize = size;
    log.add('minSize:${size.width}x${size.height}');
  }

  @override
  double get aspectRatio => _aspectRatio;

  @override
  void setAspectRatio(double value) {
    _aspectRatio = value;
    log.add('aspect:$value');
  }

  @override
  TitleBarStyle? get titleBarStyle => _titleBarStyle;

  @override
  void setTitleBarStyle(TitleBarStyle style) {
    _titleBarStyle = style;
    log.add('titleBarStyle:${style.name}');
  }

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
  void maximize() {
    _isMaximized = true;
    log.add('maximize');
  }

  @override
  void unmaximize() {
    _isMaximized = false;
    log.add('unmaximize');
  }

  @override
  void setBounds(Rect bounds) {
    _bounds = bounds;
    log.add(
      'bounds:${bounds.left},${bounds.top},${bounds.width}x${bounds.height}',
    );
  }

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

class _FakeVideoSession extends PlayerSession {
  _FakeVideoSession(BiliPlaybackService service) : super(service: service);

  int enterPipCalls = 0;
  int exitPipCalls = 0;
  int closeCalls = 0;
  bool? lastAudioOnly;
  String? loadedBvid;
  int togglePlayCalls = 0;
  int toggleMuteCalls = 0;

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
  Future<void> load(String bvid, {int? cid}) async {
    loadedBvid = bvid;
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

  int enterPipCalls = 0;
  int exitPipCalls = 0;
  int closeCalls = 0;
  int timeshiftTierCalls = 0;
  LiveTimeshiftCacheTier? lastTimeshiftTier;

  @override
  Future<void> setTimeshiftCacheTier(LiveTimeshiftCacheTier tier) async {
    timeshiftTierCalls++;
    lastTimeshiftTier = tier;
  }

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
}

const _video = VideoDetail(
  aid: 1,
  bvid: 'BV1PIP000001',
  title: '小窗测试视频',
  tid: 21,
  cid: 2,
  duration: Duration(seconds: 120),
  pic: 'https://example.invalid/cover.jpg',
  ownerName: 'UP',
  ownerFace: '',
  description: '',
  viewCount: 0,
  danmakuCount: 0,
  pages: [],
);

const _room = LiveRoom(
  roomId: 1001,
  uid: 42,
  title: '小窗测试直播',
  coverUrl: 'https://example.invalid/live.jpg',
  ownerName: 'UP',
  ownerFace: '',
  areaName: '测试',
  parentAreaName: '测试',
  areaId: 1,
  parentAreaId: 1,
  online: 100,
  live: true,
);

ProviderContainer _container({
  DesktopWindow? desktop,
  BiliPlaybackService? service,
  PlayerSession Function(BiliPlaybackService)? sessionFactory,
}) {
  final client = BiliDioClient(cookies: CookieService(CookieJar()));
  final resolvedService = service ?? _StubPlaybackService(client);
  final container = ProviderContainer(
    overrides: [
      desktopWindowProvider.overrideWithValue(
        desktop ?? const DesktopWindow.disabled(),
      ),
      miniPipPreferencesStoreProvider.overrideWithValue(
        _RecordingMiniPipStore(),
      ),
      initialSettingsProvider.overrideWithValue(const AppSettings()),
      settingsStoreProvider.overrideWithValue(_MemorySettingsStore()),
      accountProvider.overrideWith(_AnonymousAccount.new),
      playbackServiceProvider.overrideWith((ref) async => resolvedService),
      if (sessionFactory != null)
        playbackSessionProvider.overrideWith(
          (ref) =>
              PlaybackSessionController(ref, sessionFactory: sessionFactory),
        ),
    ],
  );
  addTearDown(() {
    container.dispose();
    client.close();
  });
  return container;
}

void main() {
  test(
    'video PiP lifecycle hands the session to the mini window and restores it',
    () async {
      final container = _container();
      final playback = container.read(playbackSessionProvider);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final session = _FakeVideoSession(_StubPlaybackService(client))
        ..video = _video
        ..duration = const Duration(seconds: 120)
        ..positionNotifier.value = const Duration(seconds: 15)
        ..playing = true;
      addTearDown(session.dispose);

      playback.registerVideoSession(
        session,
        bvid: _video.bvid,
        cid: 2,
        title: 'fallback',
      );
      expect(playback.hasSession, isTrue);
      expect(playback.isLive, isFalse);
      expect(playback.title, _video.title);
      expect(playback.coverUrl, _video.pic);
      expect(playback.bvid, _video.bvid);
      expect(playback.cid, 2);
      expect(playback.restoreLocation, '/player?bvid=${_video.bvid}&cid=2');
      expect(playback.videoSessionFor(_video.bvid, 2), same(session));
      expect(playback.videoSessionFor(_video.bvid, 99), isNull);

      await playback.enterVideoPip(title: 'fallback title');
      expect(session.enterPipCalls, 1);
      expect(playback.pipActive, isTrue);
      expect(playback.isPipSession(session), isTrue);
      expect(container.read(miniPipProvider).visible, isTrue);
      expect(container.read(miniPipProvider).mode, MiniPipMode.window);

      playback.restoreVideoToPage(session);
      expect(session.exitPipCalls, 1);
      expect(playback.pipActive, isFalse);
      expect(container.read(miniPipProvider).visible, isFalse);

      await playback.enterVideoPip();
      expect(playback.pipActive, isTrue);
      await playback.closeActiveSession();
      expect(session.closeCalls, 1);
      expect(playback.hasSession, isFalse);
      expect(playback.pipActive, isFalse);
      expect(container.read(miniPipProvider).visible, isFalse);
    },
  );

  test(
    'live PiP lifecycle exposes live metadata and restores the live route',
    () async {
      final container = _container();
      final playback = container.read(playbackSessionProvider);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final session = _FakeLiveSession(BiliLiveService(client))
        ..room = _room
        ..info = const LivePlayInfo(
          roomId: 1001,
          liveStatus: 1,
          areaId: 1,
          parentAreaId: 1,
          sources: [],
        )
        ..playing = true;
      addTearDown(session.dispose);

      playback.registerLiveSession(session, roomId: 1001, room: _room);
      expect(playback.isLive, isTrue);
      expect(playback.title, _room.title);
      expect(playback.coverUrl, _room.coverUrl);
      expect(playback.roomId, 1001);
      expect(playback.restoreLocation, '/live/1001');
      expect(playback.liveSessionFor(1001), same(session));

      await playback.enterLivePip(room: _room);
      expect(session.enterPipCalls, 1);
      expect(playback.pipActive, isTrue);
      expect(container.read(miniPipProvider).visible, isTrue);

      playback.leavePipForPlayer();
      expect(playback.pipActive, isFalse);
      expect(container.read(miniPipProvider).visible, isFalse);

      playback.restoreLiveToPage(session);
      expect(session.exitPipCalls, 1);

      await playback.closeActiveSession();
      expect(session.closeCalls, 1);
      expect(playback.hasSession, isFalse);
    },
  );

  test(
    'standalone mini-PiP creates a session, enters PiP and starts loading',
    () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final service = _StubPlaybackService(client);
      late _FakeVideoSession created;
      final container = _container(
        service: service,
        sessionFactory: (value) {
          created = _FakeVideoSession(value);
          return created;
        },
      );
      final playback = container.read(playbackSessionProvider);
      final started = await playback.startStandaloneVideoPip(
        'BV1STANDALONE',
        title: '独立小窗',
      );
      expect(started, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(created.loadedBvid, 'BV1STANDALONE');
      expect(created.enterPipCalls, 1);
      expect(playback.pipActive, isTrue);
      expect(playback.bvid, 'BV1STANDALONE');
      expect(container.read(miniPipProvider).visible, isTrue);
      await playback.closeActiveSession();
      expect(created.closeCalls, 1);
      addTearDown(created.dispose);
    },
  );

  test('toggle actions delegate to the active session', () async {
    final container = _container();
    final playback = container.read(playbackSessionProvider);
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    addTearDown(client.close);
    final session = _FakeVideoSession(_StubPlaybackService(client))
      ..video = _video
      ..playing = true;
    addTearDown(session.dispose);
    playback.registerVideoSession(session, bvid: _video.bvid, cid: 2);
    await playback.togglePlayPause();
    expect(session.togglePlayCalls, 1);
    expect(session.playing, isFalse);
    await playback.toggleMute();
    expect(session.toggleMuteCalls, 1);
    await playback.setAudioOnly(true);
    expect(session.lastAudioOnly, isTrue);
  });

  test(
    'MiniPipController clamps/persists width and restores desktop geometry 1:1',
    () async {
      final desktop = _FakeDesktopWindow(
        const Rect.fromLTWH(100, 80, 1120, 720),
      );
      final store = _RecordingMiniPipStore();
      final container = ProviderContainer(
        overrides: [
          desktopWindowProvider.overrideWithValue(desktop),
          miniPipPreferencesStoreProvider.overrideWithValue(store),
          initialMiniPipWidthProvider.overrideWithValue(304),
        ],
      );
      addTearDown(container.dispose);
      final mini = container.read(miniPipProvider.notifier);
      mini.open();
      expect(container.read(miniPipProvider).visible, isTrue);
      mini.setWidth(999);
      expect(container.read(miniPipProvider).width, MiniPipState.maxWidth);
      mini.setWidth(100);
      expect(container.read(miniPipProvider).width, MiniPipState.minWidth);
      mini.setWidth(360);
      expect(container.read(miniPipProvider).width, 360);
      await Future<void>.delayed(const Duration(milliseconds: 340));
      expect(store.savedWidth, 360);

      expect(mini.enterPinnedDesktop(), isTrue);
      expect(container.read(miniPipProvider).pinned, isTrue);
      expect(desktop.isAlwaysOnTop, isTrue);
      expect(desktop.isFrameless, isTrue);
      expect(desktop.isResizable, isFalse);
      expect(desktop.minimumSize, const Size(200, 40));
      expect(desktop.aspectRatio, 0);
      expect(desktop.bounds!.width, closeTo(360, 0.01));
      expect(desktop.bounds!.height, closeTo(360 * 9 / 16, 0.01));

      mini.collapse();
      expect(container.read(miniPipProvider).capsule, isTrue);
      expect(desktop.bounds!.width, closeTo(210, 0.01));
      expect(desktop.bounds!.height, closeTo(44, 0.01));
      mini.expandWindow();
      expect(container.read(miniPipProvider).capsule, isFalse);
      expect(desktop.bounds!.width, closeTo(360, 0.01));

      mini.resizePinnedWindowForDrag(300);
      expect(desktop.bounds!.width, closeTo(300, 0.01));
      mini.setWidth(300);
      expect(container.read(miniPipProvider).width, 300);
      expect(desktop.bounds!.height, closeTo(300 * 9 / 16, 0.01));

      mini.exitPinnedDesktop();
      expect(container.read(miniPipProvider).pinned, isFalse);
      expect(desktop.isAlwaysOnTop, isFalse);
      expect(desktop.isFrameless, isFalse);
      expect(desktop.isResizable, isTrue);
      expect(desktop.minimumSize, const Size(360, 560));
      expect(desktop.bounds, const Rect.fromLTWH(100, 80, 1120, 720));
      expect(desktop.titleBarStyle, TitleBarStyle.hidden);
      expect(mini.enterPinnedDesktop(), isTrue);
      mini.close();
      expect(container.read(miniPipProvider).visible, isFalse);
      expect(desktop.bounds, const Rect.fromLTWH(100, 80, 1120, 720));
      await Future<void>.delayed(const Duration(milliseconds: 340));
    },
  );

  test('MiniPipController restores a maximized desktop window', () {
    final desktop = _FakeDesktopWindow(const Rect.fromLTWH(0, 0, 1920, 1080))
      .._isMaximized = true;
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(desktop),
        miniPipPreferencesStoreProvider.overrideWithValue(
          _RecordingMiniPipStore(),
        ),
        initialMiniPipWidthProvider.overrideWithValue(304),
      ],
    );
    addTearDown(container.dispose);
    final mini = container.read(miniPipProvider.notifier);
    mini.open();
    expect(mini.enterPinnedDesktop(), isTrue);
    expect(desktop.isMaximized, isFalse);
    mini.exitPinnedDesktop();
    expect(desktop.isMaximized, isTrue);
  });

  test(
    'MiniPipController does not enter desktop pinned mode when disabled',
    () {
      final container = _container();
      final mini = container.read(miniPipProvider.notifier);
      mini.open();
      expect(mini.enterPinnedDesktop(), isFalse);
      expect(container.read(miniPipProvider).pinned, isFalse);
    },
  );

  test('MiniPipPreferencesStore round-trips the remembered width', () async {
    final directory = await Directory.systemTemp.createTemp(
      'kirami-mini-pip-prefs',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = MiniPipPreferencesStore(directory: directory);
    expect(await store.loadWidth(), isNull);
    await store.saveWidth(372);
    expect(await store.loadWidth(), 372);
  });

  test('live PiP session receives live timeshift tier setting changes', () async {
    final container = _container();
    final playback = container.read(playbackSessionProvider);
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    addTearDown(client.close);
    final session = _FakeLiveSession(BiliLiveService(client))
      ..room = _room
      ..info = const LivePlayInfo(
        roomId: 1001,
        liveStatus: 1,
        areaId: 1,
        parentAreaId: 1,
        sources: [],
      )
      ..playing = true;
    addTearDown(session.dispose);
    playback.registerLiveSession(session, roomId: 1001, room: _room);
    await playback.enterLivePip(room: _room);
    expect(container.read(miniPipProvider).visible, isTrue);

    await container
        .read(appSettingsProvider.notifier)
        .setLiveTimeshiftCacheTier(LiveTimeshiftCacheTier.off);
    expect(session.timeshiftTierCalls, 1);
    expect(session.lastTimeshiftTier, LiveTimeshiftCacheTier.off);

    await container
        .read(appSettingsProvider.notifier)
        .setLiveTimeshiftCacheTier(LiveTimeshiftCacheTier.mb256);
    expect(session.timeshiftTierCalls, 2);
    expect(session.lastTimeshiftTier, LiveTimeshiftCacheTier.mb256);
  });

  test(
    'switching from live back to video restores point-on-demand cache profile',
    () async {
      final container = _container();
      final playback = container.read(playbackSessionProvider);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final session = _FakeLiveSession(BiliLiveService(client))
        ..room = _room
        ..info = const LivePlayInfo(
          roomId: 1001,
          liveStatus: 1,
          areaId: 1,
          parentAreaId: 1,
          sources: [],
        )
        ..playing = true;
      addTearDown(session.dispose);
      playback.registerLiveSession(session, roomId: 1001, room: _room);
      final native = _EngineNativePlayer();
      PlayerEngine.setPlayerForTesting(_EnginePlayer(native));
      addTearDown(() => PlayerEngine.setPlayerForTesting(null));

      await playback.closeActiveSession();
      expect(session.closeCalls, 1);
      expect(
        native.commands,
        containsAll([
          ['set', 'cache', 'yes'],
          ['set', 'force-seekable', 'no'],
          ['set', 'demuxer-max-bytes', '33554432'],
          ['set', 'demuxer-max-back-bytes', '16777216'],
          ['set', 'demuxer-readahead-secs', '12'],
        ]),
      );
    },
  );

  test(
    'active page PiP starter can be registered, triggered and cleared',
    () async {
      final container = _container();
      final controller = container.read(playbackSessionProvider);
      expect(await controller.triggerActivePagePip(), isFalse);
      final token = Object();
      var calls = 0;
      controller.registerPagePipStarter(token, () async {
        calls++;
      });
      expect(await controller.triggerActivePagePip(), isTrue);
      expect(calls, 1);
      controller.clearPagePipStarter(Object());
      expect(await controller.triggerActivePagePip(), isTrue);
      expect(calls, 2);
      controller.clearPagePipStarter(token);
      expect(await controller.triggerActivePagePip(), isFalse);
    },
  );
}
