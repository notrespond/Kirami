import 'dart:io';

import 'package:bilipure/core/asr/local_asr_plugin_manager.dart';
import 'package:bilipure/core/asr/local_asr_subtitle_controller.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/playback_session_controller.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/storage/mini_pip_preferences_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/history_entry.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/history_provider.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/providers/local_asr_provider.dart';
import 'package:bilipure/providers/mini_pip_provider.dart';
import 'package:bilipure/providers/player_providers.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:bilipure/ui/pages/player/player_page.dart';

import 'local_asr_test_helpers.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

class _EmptyHistoryController extends HistoryController {
  @override
  Future<List<HistoryEntry>> build() async => const [];
}

class _RecordingMiniPipStore extends MiniPipPreferencesStore {
  @override
  Future<double?> loadWidth() async => null;

  @override
  Future<void> saveWidth(double width) async {}
}

class _PageGuardVideoSession extends PlayerSession {
  _PageGuardVideoSession(BiliPlaybackService service) : super(service: service);

  int enterPipCalls = 0;
  int exitPipCalls = 0;
  int disposeCalls = 0;
  int closeCalls = 0;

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
  void dispose() {
    disposeCalls++;
    super.dispose();
  }
}

class _PageGuardLiveSession extends LiveSession {
  _PageGuardLiveSession(BiliLiveService service) : super(service: service);

  int enterPipCalls = 0;
  int exitPipCalls = 0;
  int disposeCalls = 0;
  int closeCalls = 0;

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
  void dispose() {
    disposeCalls++;
    super.dispose();
  }
}

const _video = VideoDetail(
  aid: 1,
  bvid: 'BV1PAGE00001',
  title: 'Page Guard',
  tid: 21,
  cid: 2,
  duration: Duration(seconds: 120),
  pic: '',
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
  title: 'Page Guard Live',
  coverUrl: '',
  ownerName: 'UP',
  ownerFace: '',
  areaName: '??',
  parentAreaName: '??',
  areaId: 1,
  parentAreaId: 1,
  online: 100,
  live: true,
);

class _RecordingLocalAsrController extends LocalAsrController {
  _RecordingLocalAsrController()
    : super(manager: FakePluginManager(installedValue: true));

  final List<Object?> disabledOwners = [];

  @override
  Future<void> disable({Object? owner}) {
    disabledOwners.add(owner);
    return Future<void>.value();
  }
}

ProviderContainer _makeContainer(
  BiliDioClient client, {
  LocalAsrController? localAsrController,
}) {
  final asrDir = Directory.systemTemp.createTempSync('bilipure-asr-pip-');
  addTearDown(() {
    if (asrDir.existsSync()) asrDir.deleteSync(recursive: true);
  });
  return ProviderContainer(
    overrides: [
      localAsrPluginManagerProvider.overrideWith(
        (ref) => LocalAsrPluginManager(pluginDirProvider: () async => asrDir),
      ),
      if (localAsrController != null)
        localAsrControllerProvider.overrideWith((ref) => localAsrController),
      desktopWindowProvider.overrideWithValue(const DesktopWindow.disabled()),
      miniPipPreferencesStoreProvider.overrideWithValue(
        _RecordingMiniPipStore(),
      ),
      initialSettingsProvider.overrideWithValue(const AppSettings()),
      accountProvider.overrideWith(_AnonymousAccount.new),
      historyCloudSyncProvider.overrideWith((ref) {}),
      historyProvider.overrideWith(_EmptyHistoryController.new),
      playbackServiceProvider.overrideWith(
        (ref) async => _StubPlaybackService(client),
      ),
      liveServiceProvider.overrideWith((ref) async => BiliLiveService(client)),
    ],
  );
}

void main() {
  testWidgets(
    'PlayerPage dispose after PiP handoff keeps the session owned by PiP',
    (tester) async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final localAsr = _RecordingLocalAsrController();
      addTearDown(() => (localAsr.manager as FakePluginManager).dispose());
      final container = _makeContainer(
        client,
        localAsrController: localAsr,
      );
      addTearDown(container.dispose);
      final playback = container.read(playbackSessionProvider);
      final session = _PageGuardVideoSession(_StubPlaybackService(client))
        ..video = _video
        ..error = 'stub';
      addTearDown(session.dispose);
      playback.registerVideoSession(
        session,
        bvid: _video.bvid,
        cid: _video.cid,
        title: _video.title,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: PlayerPage(bvid: 'BV1PAGE00001', cid: 2),
            ),
          ),
        ),
      );
      await tester.pump();

      await playback.enterVideoPip(title: _video.title);
      expect(playback.isPipSession(session), isTrue);
      final exitsBeforeDispose = session.exitPipCalls;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(session.disposeCalls, 0);
      expect(session.closeCalls, 0);
      expect(session.exitPipCalls, exitsBeforeDispose);
      expect(playback.isPipSession(session), isTrue);
      expect(
        localAsr.disabledOwners.any((owner) => identical(owner, session)),
        isTrue,
        reason: 'leaving PlayerPage (even into PiP) must stop local ASR',
      );
      expect(tester.takeException(), isNull);
      await playback.closeActiveSession();
    },
  );

  testWidgets(
    'LivePlayerPage dispose after PiP handoff keeps the live session alive',
    (tester) async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final localAsr = _RecordingLocalAsrController();
      addTearDown(() => (localAsr.manager as FakePluginManager).dispose());
      final container = _makeContainer(
        client,
        localAsrController: localAsr,
      );
      addTearDown(container.dispose);
      final playback = container.read(playbackSessionProvider);
      final session = _PageGuardLiveSession(BiliLiveService(client))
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

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: LivePlayerPage(roomId: 1001, room: _room),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await playback.enterLivePip(room: _room);
      expect(playback.isPipSession(session), isTrue);
      final exitsBeforeDispose = session.exitPipCalls;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(session.disposeCalls, 0);
      expect(session.closeCalls, 0);
      expect(session.exitPipCalls, exitsBeforeDispose);
      expect(playback.isPipSession(session), isTrue);
      expect(
        localAsr.disabledOwners.any((owner) => identical(owner, session)),
        isTrue,
        reason: 'leaving LivePlayerPage (even into PiP) must stop local ASR',
      );
      expect(tester.takeException(), isNull);
      await playback.closeActiveSession();
    },
  );
}
