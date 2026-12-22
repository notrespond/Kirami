import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models/live_room.dart';
import '../../providers/account_provider.dart';
import '../../providers/app_settings_provider.dart';
import '../../providers/history_provider.dart';
import '../../providers/mini_pip_provider.dart';
import '../../providers/player_providers.dart';
import '../../providers/player_volume_provider.dart';
import '../../providers/recent_video_provider.dart';
import '../live/live_session.dart';
import '../storage/player_volume_store.dart';
import 'active_player_registry.dart';
import 'bili_playback_service.dart';
import 'player_engine.dart';
import 'player_session.dart';
import 'quality_policy.dart';
import 'shader_service.dart';

/// Global lightweight owner of the one active playback session.
///
/// The heavy detail pages (comments, recommendations, emote panels...) dispose
/// normally when they enter mini-PiP. Only the live [PlayerSession] or
/// [LiveSession] — which keeps the existing libmpv decoder, texture and
/// metadata — survives under this controller, so the floating PiP widget can
/// mount the exact same [VideoController] instance without reloading.
final playbackSessionProvider =
    ChangeNotifierProvider<PlaybackSessionController>(
      (ref) => PlaybackSessionController(ref),
    );

class PlaybackSessionController extends ChangeNotifier {
  PlaybackSessionController(
    this._ref, {
    @visibleForTesting this.sessionFactory,
  }) {
    _ref.listen(appSettingsProvider, (previous, next) {
      if (previous?.liveTimeshiftCacheTier == next.liveTimeshiftCacheTier) {
        return;
      }
      final live = _liveSession;
      if (live == null || live.isClosed) return;
      unawaited(live.setTimeshiftCacheTier(next.liveTimeshiftCacheTier));
    });
  }

  final Ref _ref;
  final PlayerSession Function(BiliPlaybackService service)? sessionFactory;

  PlayerSession? _videoSession;
  LiveSession? _liveSession;

  String _videoBvid = '';
  int? _videoCid;
  String _videoFallbackTitle = '';
  String _videoFallbackCover = '';
  int _liveRoomId = 0;
  LiveRoom? _liveFallbackRoom;
  String? _volumeKey;
  bool _pipActive = false;
  Object? _pagePipToken;
  Future<void> Function()? _pagePipStarter;

  /// Monotonic token used to cancel stale session transitions. Every
  /// prepare/close request bumps it synchronously; a transition gate resolves
  /// `false` when a newer transition superseded it while teardown was running.
  int _transitionEpoch = 0;
  Future<void> _transitionTail = Future<void>.value();

  int get transitionEpoch => _transitionEpoch;

  bool isTransitionCurrent(int epoch) => epoch == _transitionEpoch;

  PlayerSession? get videoSession => _videoSession;
  LiveSession? get liveSession => _liveSession;
  bool get hasSession => _videoSession != null || _liveSession != null;
  bool get isLive => _liveSession != null;
  bool get pipActive => _pipActive;

  Listenable? get activeListenable => _videoSession ?? _liveSession;

  VideoController? get videoController =>
      _videoSession?.videoController ?? _liveSession?.videoController;

  bool isPipSession(Object? session) {
    if (!_pipActive || session == null) return false;
    return identical(session, _videoSession) ||
        identical(session, _liveSession);
  }

  String get bvid {
    final liveVideo = _videoSession?.video?.bvid;
    if (liveVideo != null && liveVideo.isNotEmpty) return liveVideo;
    return _videoBvid;
  }

  int? get cid {
    final session = _videoSession;
    if (session == null) return _videoCid;
    final value = session.currentCid ?? session.video?.cid ?? _videoCid;
    return value != null && value > 0 ? value : null;
  }

  int get roomId {
    final session = _liveSession;
    if (session != null) {
      final value = session.info?.roomId ?? session.room?.roomId ?? 0;
      if (value > 0) return value;
    }
    return _liveRoomId;
  }

  String get title {
    final video = _videoSession;
    if (video != null) {
      final value = video.video?.title.trim() ?? '';
      if (value.isNotEmpty) return value;
      return _videoFallbackTitle.trim().isNotEmpty
          ? _videoFallbackTitle.trim()
          : '小窗播放';
    }
    final live = _liveSession;
    if (live != null) {
      final value = live.room?.title.trim() ?? '';
      if (value.isNotEmpty) return value;
      final fallback = _liveFallbackRoom?.title.trim() ?? '';
      if (fallback.isNotEmpty) return fallback;
      final id = roomId;
      return id > 0 ? '直播间 $id' : '直播小窗';
    }
    return '';
  }

  String get coverUrl {
    final video = _videoSession;
    if (video != null) {
      final value = video.video?.pic.trim() ?? '';
      if (value.isNotEmpty) return value;
      return _videoFallbackCover;
    }
    final live = _liveSession;
    if (live != null) {
      final value = live.room?.coverUrl.trim() ?? '';
      if (value.isNotEmpty) return value;
      return _liveFallbackRoom?.coverUrl.trim() ?? '';
    }
    return '';
  }

  bool get hasValidFrame {
    final video = _videoSession;
    if (video != null) return video.pipVideoVisible;
    final live = _liveSession;
    return live != null && live.pipVideoVisible;
  }

  bool get isPlaying {
    final video = _videoSession;
    if (video != null) return video.playing;
    return _liveSession?.playing ?? false;
  }

  bool get isBuffering {
    final video = _videoSession;
    if (video != null) return video.buffering;
    return _liveSession?.buffering ?? false;
  }

  bool get isLiveEnded => _liveSession?.streamEnded ?? false;

  double get volume {
    final video = _videoSession;
    if (video != null) return video.volume;
    return _liveSession?.volume ?? 0;
  }

  bool get muted {
    final video = _videoSession;
    if (video != null) return video.muted || video.volume <= 0;
    final live = _liveSession;
    return live == null || live.muted || live.volume <= 0;
  }

  bool get isAudioOnly =>
      _videoSession?.audioOnly ?? _liveSession?.audioOnly ?? false;

  Duration get duration => _videoSession?.duration ?? Duration.zero;

  ValueListenable<Duration>? get positionListenable =>
      _videoSession?.positionNotifier;

  String? get restoreLocation {
    if (_liveSession != null) {
      final id = roomId;
      return id > 0 ? '/live/$id' : '/live';
    }
    final currentBvid = bvid;
    if (currentBvid.isEmpty) return null;
    final currentCid = cid;
    return Uri(
      path: '/player',
      queryParameters: {
        'bvid': currentBvid,
        if (currentCid != null && currentCid > 0) 'cid': '$currentCid',
      },
    ).toString();
  }

  bool matchesVideo(String bvid, int? cid) {
    final session = _videoSession;
    if (session == null || session.isClosed) return false;
    final currentBvid = session.video?.bvid ?? _videoBvid;
    if (currentBvid != bvid) return false;
    if (cid == null || cid <= 0) return true;
    final activeCid = session.currentCid ?? session.video?.cid;
    return activeCid == cid;
  }

  PlayerSession? videoSessionFor(String bvid, int? cid) {
    return matchesVideo(bvid, cid) ? _videoSession : null;
  }

  LiveSession? liveSessionFor(int roomId) {
    final session = _liveSession;
    if (session == null || session.isClosed) return null;
    if (roomId <= 0) return session;
    final actual = session.info?.roomId ?? session.room?.roomId ?? 0;
    if (actual == roomId || _liveRoomId == roomId) return session;
    return null;
  }

  void registerVideoSession(
    PlayerSession session, {
    required String bvid,
    int? cid,
    String title = '',
    String coverUrl = '',
  }) {
    _videoSession = session;
    _videoBvid = bvid;
    _videoCid = cid;
    _videoFallbackTitle = title;
    _videoFallbackCover = coverUrl;
    _volumeKey = PlayerVolumeKeys.video(bvid);
    _pipActive = false;
    notifyListeners();
  }

  void registerLiveSession(
    LiveSession session, {
    required int roomId,
    LiveRoom? room,
  }) {
    _liveSession = session;
    _liveRoomId = roomId;
    _liveFallbackRoom = room;
    _volumeKey = PlayerVolumeKeys.live(roomId);
    _pipActive = false;
    final settings = _ref.read(appSettingsProvider);
    if (session.timeshiftTier != settings.liveTimeshiftCacheTier) {
      unawaited(session.setTimeshiftCacheTier(settings.liveTimeshiftCacheTier));
    }
    notifyListeners();
  }

  void detachVideoSession(PlayerSession session) {
    if (!identical(_videoSession, session)) return;
    _videoSession = null;
    _videoBvid = '';
    _videoCid = null;
    _videoFallbackTitle = '';
    _videoFallbackCover = '';
    _volumeKey = null;
    if (_liveSession == null) _pipActive = false;
    notifyListeners();
  }

  void detachLiveSession(LiveSession session) {
    if (!identical(_liveSession, session)) return;
    _liveSession = null;
    _liveRoomId = 0;
    _liveFallbackRoom = null;
    _volumeKey = null;
    if (_videoSession == null) _pipActive = false;
    notifyListeners();
  }

  void registerPagePipStarter(Object token, Future<void> Function() starter) {
    _pagePipToken = token;
    _pagePipStarter = starter;
  }

  void clearPagePipStarter(Object token) {
    if (!identical(_pagePipToken, token)) return;
    _pagePipToken = null;
    _pagePipStarter = null;
  }

  Future<bool> triggerActivePagePip() async {
    final starter = _pagePipStarter;
    if (starter == null) return false;
    await starter();
    return true;
  }

  /// Serializes one ownership transition. [teardown] always runs after any
  /// previous transition finished; the returned gate completes only after the
  /// old sessions are fully released. It resolves `false` when [epoch] was
  /// superseded by a newer transition while waiting/running, letting callers
  /// abort new-player creation without leaving an orphan.
  Future<bool> _enqueueTransition(
    int epoch,
    Future<void> Function() teardown,
  ) {
    final previous = _transitionTail;
    final completer = Completer<bool>();
    _transitionTail = () async {
      try {
        await previous;
      } catch (_) {
        // Previous transitions complete their own errors; keep the queue alive.
      }
      try {
        await teardown();
      } catch (error) {
        debugPrint('[playback] transition teardown failed: $error');
      }
      if (!completer.isCompleted) {
        completer.complete(epoch == _transitionEpoch);
      }
    }();
    return completer.future;
  }

  /// Awaitable, serialized teardown before opening a video player. Returns a
  /// gate that resolves true when this transition is still current and all
  /// prior sessions / engine ownership were released.
  Future<bool> prepareForNewVideo(String bvid, int? cid) {
    final epoch = ++_transitionEpoch;
    return _enqueueTransition(epoch, () async {
      if (matchesVideo(bvid, cid)) return;
      await _teardownSessions();
    });
  }

  /// Awaitable, serialized teardown before opening a live player. Returns a
  /// gate that resolves true when this transition is still current and all
  /// prior sessions / engine ownership were released.
  Future<bool> prepareForNewLive(int roomId) {
    final epoch = ++_transitionEpoch;
    return _enqueueTransition(epoch, () async {
      if (liveSessionFor(roomId) != null) return;
      await _teardownSessions();
    });
  }

  Future<void> _teardownSessions() async {
    final oldVideo = _videoSession;
    final oldLive = _liveSession;
    _videoSession = null;
    _liveSession = null;
    _videoBvid = '';
    _videoCid = null;
    _videoFallbackTitle = '';
    _videoFallbackCover = '';
    _liveRoomId = 0;
    _liveFallbackRoom = null;
    _volumeKey = null;
    _pipActive = false;
    _pagePipToken = null;
    _pagePipStarter = null;
    _ref.read(miniPipProvider.notifier).close();
    if (identical(ActivePlayerRegistry.session, oldVideo)) {
      ActivePlayerRegistry.session = null;
    }
    notifyListeners();
    if (oldVideo != null) {
      _recordVideoHistory(oldVideo);
      try {
        await oldVideo.closeAndRelease();
      } catch (error) {
        debugPrint('[playback] close video session failed: $error');
      }
    }
    if (oldLive != null) {
      try {
        await oldLive.closeAndRelease();
      } catch (error) {
        debugPrint('[playback] close live session failed: $error');
      }
    }
    // Live sessions own a dedicated libmpv instance, but explicitly restore
    // the shared point-on-demand network/cache profile before any video
    // session is created so force-seekable/large back-buffer settings can
    // never leak across playback modes.
    try {
      await PlayerEngine.restoreBaseNetworkProfile();
    } catch (error) {
      debugPrint('[playback] restore base network profile failed: $error');
    }
  }

  void _clearVideoPageCallbacks(PlayerSession session) {
    session.subtitles.onPreferencesChanged = null;
    session
      ..onDmMaskMetaChanged = null
      ..onQualityChanged = null
      ..onShaderProfileChanged = null
      ..onShaderTierChanged = null
      ..onForceUpscaleChanged = null
      ..onVolumeUserChanged = null
      ..onDanmakuOptionChanged = null
      ..onDanmakuSendChanged = null
      ..onFilterChanged = null
      ..onDanmakuMergeDuplicatesChanged = null
      ..onDanmakuPerformanceModeChanged = null
      ..onDanmakuSmartMaskChanged = null
      ..onDanmakuSmartMaskFeatherChanged = null
      ..onAudioNormalizationChanged = null
      ..onAudioNormalizationTargetChanged = null
      ..onHardwareDecodingChanged = null
      ..onResolveResumePosition = null;
  }

  void _bindVideoPipCallbacks(PlayerSession session) {
    _clearVideoPageCallbacks(session);
    final key = _volumeKey;
    session.onVolumeUserChanged = key == null || key.isEmpty
        ? null
        : (volume, muted, immediate) {
            unawaited(
              _ref
                  .read(playerVolumesProvider.notifier)
                  .setVolumeState(key, volume: volume, muted: muted),
            );
          };
  }

  void _clearLivePageCallbacks(LiveSession session) {
    session
      ..onQualityChanged = null
      ..onShaderProfileChanged = null
      ..onShaderTierChanged = null
      ..onDanmakuOptionChanged = null
      ..onVolumeUserChanged = null
      ..onAudioNormalizationChanged = null
      ..onAudioNormalizationTargetChanged = null;
  }

  void _bindLivePipCallbacks(LiveSession session) {
    _clearLivePageCallbacks(session);
    final key = _volumeKey;
    session.onVolumeUserChanged = key == null || key.isEmpty
        ? null
        : (volume, muted, immediate) {
            unawaited(
              _ref
                  .read(playerVolumesProvider.notifier)
                  .setVolumeState(key, volume: volume, muted: muted),
            );
          };
  }

  Future<void> enterVideoPip({String? title, String? coverUrl}) async {
    final session = _videoSession;
    if (session == null || session.isClosed) return;
    if (title != null && title.trim().isNotEmpty) {
      _videoFallbackTitle = title.trim();
    }
    if (coverUrl != null && coverUrl.trim().isNotEmpty) {
      _videoFallbackCover = coverUrl.trim();
    }
    _bindVideoPipCallbacks(session);
    _pipActive = true;
    notifyListeners();
    await session.enterPipMode();
    if (session.isClosed) return;
    _ref.read(miniPipProvider.notifier).open();
  }

  Future<void> enterLivePip({LiveRoom? room}) async {
    final session = _liveSession;
    if (session == null || session.isClosed) return;
    if (room != null) _liveFallbackRoom = room;
    _bindLivePipCallbacks(session);
    _pipActive = true;
    notifyListeners();
    await session.enterPipMode();
    if (session.isClosed) return;
    _ref.read(miniPipProvider.notifier).open();
  }

  void restoreVideoToPage(PlayerSession session) {
    if (!identical(_videoSession, session)) return;
    _pipActive = false;
    _ref.read(miniPipProvider.notifier).close();
    notifyListeners();
    unawaited(session.exitPipMode());
  }

  void restoreLiveToPage(LiveSession session) {
    if (!identical(_liveSession, session)) return;
    _pipActive = false;
    _ref.read(miniPipProvider.notifier).close();
    notifyListeners();
    unawaited(session.exitPipMode());
  }

  /// Leaves PiP UI before navigating back to the player page. The page adopts
  /// the still-alive session and calls [restoreVideoToPage]/[restoreLiveToPage].
  void leavePipForPlayer() {
    _pipActive = false;
    _ref.read(miniPipProvider.notifier).close();
    notifyListeners();
  }

  Future<void> closeActiveSession() async {
    final epoch = ++_transitionEpoch;
    await _enqueueTransition(epoch, _teardownSessions);
  }

  Future<bool> startStandaloneVideoPip(
    String bvid, {
    String title = '',
    String coverUrl = '',
  }) async {
    final value = bvid.trim();
    if (value.isEmpty) return false;
    final service = await _ref.read(playbackServiceProvider.future);
    final settings = _ref.read(appSettingsProvider);
    final account =
        _ref.read(accountProvider).asData?.value ??
        _ref.read(accountProvider.notifier).lastAccount;
    final tierQn = PlayerQualityPolicy.videoTierQn(
      vip: account?.vip.isActive ?? false,
    );
    final epoch = ++_transitionEpoch;
    final ready = await _enqueueTransition(epoch, _teardownSessions);
    if (!ready) return false;
    final session =
        sessionFactory?.call(service) ?? PlayerSession(service: service);
    session
      ..shaderProfile = UpscaleProfile.off
      ..preferredShaderProfile = settings.shaderProfile
      ..shaderTier = settings.shaderTier
      ..forceUpscale = settings.forceUpscale
      ..rtxVsr = settings.rtxVsr
      ..outputDriver = settings.outputDriver
      ..hardwareDecoding = settings.hardwareDecoding
      ..preferredQn = settings.lastVideoQualityQn ?? tierQn
      ..fallbackQn = tierQn
      ..rememberedQualityQn = settings.lastVideoQualityQn
      ..volume = settings.playerMuted ? 0 : settings.playerVolume
      ..lastNonZeroVolume = settings.playerVolume > 0
          ? settings.playerVolume
          : 80
      ..muted = settings.playerMuted
      ..audioNormalizationEnabled = settings.audioNormalizationEnabled
      ..audioNormalizationTarget = settings.audioNormalizationTarget;
    registerVideoSession(
      session,
      bvid: value,
      title: title,
      coverUrl: coverUrl,
    );
    await enterVideoPip(title: title, coverUrl: coverUrl);
    unawaited(session.load(value).catchError((Object _) {}));
    return true;
  }

  Future<void> togglePlayPause() async {
    final video = _videoSession;
    if (video != null) {
      await video.togglePlay();
      return;
    }
    await _liveSession?.togglePlay();
  }

  Future<bool> toggleMute() async {
    final video = _videoSession;
    if (video != null) return video.toggleMute();
    final live = _liveSession;
    if (live != null) return live.toggleMute();
    return false;
  }

  Future<void> setAudioOnly(bool value) async {
    final video = _videoSession;
    if (video != null) {
      await video.setAudioOnly(value);
      return;
    }
    await _liveSession?.setAudioOnly(value);
  }

  /// Sizes the active session's output texture to the mini-PiP surface.
  Future<void> setPipTextureSize(
    Size logicalSize,
    double devicePixelRatio,
  ) async {
    if (!_pipActive || logicalSize.isEmpty) return;
    final video = _videoSession;
    if (video != null) {
      await video.setPipTextureSize(logicalSize, devicePixelRatio);
      return;
    }
    await _liveSession?.setPipTextureSize(logicalSize, devicePixelRatio);
  }

  void _recordVideoHistory(PlayerSession session) {
    final video = session.video;
    if (video == null || !session.ready) return;
    try {
      final history = _ref.read(historyProvider.notifier);
      unawaited(
        history
            .record(
              bvid: video.bvid,
              aid: video.aid,
              cid: session.currentCid ?? video.cid,
              partTitle: session.currentPage?.part ?? '',
              title: video.title,
              coverUrl: video.pic,
              ownerName: video.ownerName,
              ownerMid: video.ownerMid,
              duration: session.duration,
              position: session.position,
              qualityLabel: session.qualityLabel,
              completed: session.completed,
              forceCloud: true,
            )
            .catchError((Object _) {}),
      );
    } catch (_) {
      // History persistence is best-effort during teardown.
    }
    try {
      final cid = session.currentCid ?? video.cid;
      _ref
          .read(recentVideoProvider.notifier)
          .updateSnapshot(
            bvid: video.bvid,
            aid: video.aid,
            cid: cid > 0 ? cid : null,
            title: video.title,
            ownerName: video.ownerName,
            ownerAvatar: video.ownerFace,
            ownerMid: video.ownerMid,
            position: session.position,
            duration: session.duration > Duration.zero
                ? session.duration
                : video.duration,
            completed: session.completed,
          );
    } catch (_) {
      // Recent-video metadata is best-effort as well.
    }
  }

  @override
  void dispose() {
    final oldVideo = _videoSession;
    final oldLive = _liveSession;
    _videoSession = null;
    _liveSession = null;
    if (oldVideo != null) unawaited(oldVideo.closeAndRelease());
    if (oldLive != null) unawaited(oldLive.closeAndRelease());
    super.dispose();
  }
}
