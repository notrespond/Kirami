import 'dart:async';
import 'dart:ui' show Size;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/player/audio_loudness_normalizer.dart';
import '../../../core/player/player_engine.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/player/super_resolution_renderer.dart';
import '../../../utils/first_frame_profiler.dart';
import '../../../utils/memory_probe.dart';
import '../../../models/app_settings.dart';
import '../../../models/playback_stream.dart';
import '../engine/anime_http_client.dart';
import '../engine/hls_ad_filter_proxy.dart';
import '../models/anime_stream_models.dart';

/// Playback state for an external anime stream. It reuses the shared
/// [PlayerEngine] but never touches Bilibili's [PlayerSession] state.
class AnimePlaybackSession extends ChangeNotifier {
  AnimePlaybackSession({ShaderService? shaders, AnimeHttpClient? httpClient})
    : _shaders = shaders ?? ShaderService.shared,
      _http = httpClient ?? AnimeHttpClient() {
    MemoryProbe.trackAnimeSession(this);
  }

  final ShaderService _shaders;
  static final _streamLoadSessions =
      Expando<WeakReference<AnimePlaybackSession>>();
  final AnimeHttpClient _http;
  Player? _player;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  int _loadGeneration = 0;
  String? _openedUri;
  bool _readaheadRestored = false;
  bool _disposed = false;
  bool _exiting = false;
  CancelToken? _loadCancel;
  HlsAdFilterProxy? _adProxy;
  AppSettings? _settings;
  UpscaleProfile shaderProfile = UpscaleProfile.anime4k;
  bool danmakuVisible = true;
  bool tierExplicit = false;
  String? shaderNotice;

  /// Reports user-initiated volume changes for persistence.
  void Function(double volume, bool muted, bool immediate)? onVolumeUserChanged;
  bool _hasExplicitInitialVolume = false;
  bool _volumeRamping = false;
  bool _volumeFadingOut = false;
  int _volumeRamp = 0;
  double? _lastAppliedMpvVolume;
  bool audioNormalizationEnabled = false;
  AudioNormalizationTarget audioNormalizationTarget =
      AudioNormalizationTarget.standard;
  ValueChanged<bool>? onAudioNormalizationChanged;
  ValueChanged<AudioNormalizationTarget>? onAudioNormalizationTargetChanged;

  void setInitialVolume({required double volume, required bool muted}) {
    final normalized = volume.clamp(0, 100).toDouble();
    _hasExplicitInitialVolume = true;
    this.muted = muted;
    lastNonZeroVolume = normalized > 0 ? normalized : 80;
    this.volume = muted ? 0 : normalized;
  }
  String? _appliedShaderSignature;
  ({int epoch, String signature})? _preparedPgcDecoding;
  SuperResolutionRenderer? _renderer;
  Size? _renderViewport;
  Size? _displayPhysicalSize;
  double _renderDevicePixelRatio = 1;
  int _sourceWidth = 0;
  int _sourceHeight = 0;
  int _streamEpoch = 0;
  int? _confirmedStreamEpoch;
  bool _pgcAutoplay = true;
  int _renderReappliedEpoch = 0;
  Timer? _hwdecProbeTimer;
  bool _hwdecFallbackTried = false;
  bool _mediaSnapshotRequested = false;

  bool loading = false;
  bool ready = false;
  bool firstFrameReady = false;
  bool playing = false;
  bool buffering = false;
  bool completed = false;
  String? error;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration buffered = Duration.zero;

  /// Exact M3U8 duration. When non-zero it is authoritative and mpv's
  /// cache-growing `duration` reports are ignored.
  Duration knownDuration = Duration.zero;

  /// Official Bilibili PGC DASH state. External M3U8 playback leaves both
  /// fields null so the quality menu can hide itself.
  PlaybackStreamInfo? biliStream;
  int? biliQuality;

  Duration get effectiveDuration {
    if (knownDuration > Duration.zero) {
      // Only a position that somehow exceeded the measured playlist may
      // raise the cap; never let mpv's buffer/duration growth do it.
      return position > knownDuration ? position : knownDuration;
    }
    return duration;
  }

  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> bufferedNotifier = ValueNotifier(Duration.zero);

  /// Dedicated rate listenable so anime speed UI updates in isolation.
  final ValueNotifier<double> rateNotifier = ValueNotifier<double>(1.0);
  ValueListenable<double> get rateListenable => rateNotifier;
  double volume = 80;
  double lastNonZeroVolume = 80;
  bool muted = false;
  double rate = 1;
  Duration adSkipped = Duration.zero;
  bool adFilterActive = false;

  /// True once the page has started its irreversible exit sequence.
  bool get isExiting => _exiting;

  bool get _inactive => _disposed || _exiting;

  /// Locks the session synchronously and silences the shared mpv instance.
  ///
  /// Only the underlying player is touched: [volume], [muted],
  /// [lastNonZeroVolume] and the persistence callback keep the user's saved
  /// state. `stop()` is deliberately left to [dispose] so the route transition
  /// still shows the frozen last frame (zero-black exit).
  void requestExit() {
    if (_exiting) return;
    _exiting = true;
    _loadGeneration++;
    _loadCancel?.cancel('player_exit');
    _loadCancel = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _adProxy?.dispose();
    _adProxy = null;
    _volumeRamp++;
    _volumeRamping = false;
    _volumeFadingOut = true;
    final player = _player;
    if (player != null) {
      unawaited(
        player.setVolume(0).catchError((Object error) {
          debugPrint('[anime] exit mute failed: $error');
        }),
      );
      unawaited(
        player.pause().catchError((Object error) {
          debugPrint('[anime] exit pause failed: $error');
        }),
      );
    }
    // A late `error`/`completed` event must never trigger a retry or the next
    // episode while the route is leaving.
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }

  /// Aborts any in-flight playlist prepare / stream open (for example on load
  /// timeout or source switch) so stale loads cannot finish late or keep
  /// holding `HlsAdFilterProxy` and libmpv network retries.
  void cancelLoad({bool stopPlayer = true}) {
    if (_disposed) return;
    _loadGeneration++;
    _streamEpoch++;
    _loadCancel?.cancel('load_cancelled');
    _loadCancel = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _adProxy?.dispose();
    _adProxy = null;
    adSkipped = Duration.zero;
    adFilterActive = false;
    loading = false;
    buffering = false;
    if (stopPlayer && _player != null && PlayerEngine.isOwnedBy(this)) {
      unawaited(PlayerEngine.stopActiveStream(this));
    }
    _notify();
  }

  Future<void> initialize() async {
    if (_player != null) return;
    final player = await PlayerEngine.acquire(this, stopPrevious: true);
    _player = player;
    if (_inactive) {
      // The page exited while libmpv was still loading. Take ownership back
      // so the engine's stop actually reaches this instance, and skip every
      // subscription/renderer setup below.
      unawaited(PlayerEngine.suspend(this));
      return;
    }
    final settings = _settings;
    if (_hasExplicitInitialVolume) {
      volume = muted ? 0 : volume.clamp(0, 100).toDouble();
      if (lastNonZeroVolume <= 0) {
        lastNonZeroVolume = volume > 0 ? volume : 80;
      }
    } else if (settings != null) {
      volume = settings.playerMuted
          ? 0
          : settings.playerVolume.clamp(0, 100).toDouble();
      lastNonZeroVolume = settings.playerVolume.clamp(0, 100).toDouble();
      if (lastNonZeroVolume <= 0) {
        lastNonZeroVolume = volume > 0 ? volume : 80;
      }
      muted = settings.playerMuted;
    } else {
      volume = muted ? 0 : volume.clamp(0, 100).toDouble();
    }
    try {
      await _writeMpvVolume(volume);
    } catch (error) {
      debugPrint('[anime] initial volume failed: $error');
    }
    if (_inactive) {
      unawaited(PlayerEngine.suspend(this));
      return;
    }
    final controller = PlayerEngine.videoController;
    if (controller != null) {
      _renderer = SuperResolutionRenderer(videoController: controller);
      final viewport = _renderViewport;
      if (viewport != null) {
        _renderer!.setViewport(viewport, _renderDevicePixelRatio);
      }
      _renderer!.setDisplayPhysicalSize(_displayPhysicalSize);
      // Never request a texture before the first settings document exists;
      // the page defaults enhancement off, so native size is the safe start.
      _renderer!.update(
        enabled:
            settings != null &&
            (settings.animeShaderEnabled || settings.rtxVsr),
        sourceWidth: _sourceWidth,
        sourceHeight: _sourceHeight,
        forceUpscale: settings?.forceUpscale ?? false,
      );
    }
    _subscribe(player);
  }

  void setRenderViewport(Size logicalSize, double devicePixelRatio) {
    _renderViewport = logicalSize;
    _renderDevicePixelRatio = devicePixelRatio;
    _renderer?.setViewport(logicalSize, devicePixelRatio);
  }

  /// Physical size of the monitor, used only as the forced upscale cap.
  void setDisplayPhysicalSize(Size? size) {
    _displayPhysicalSize = size;
    _renderer?.setDisplayPhysicalSize(size);
  }

  Size get viewportPhysicalSize => Size(
    ((_renderViewport?.width ?? 0) * _renderDevicePixelRatio).roundToDouble(),
    ((_renderViewport?.height ?? 0) * _renderDevicePixelRatio).roundToDouble(),
  );

  String get currentStreamUrl => _openedUri ?? '';

  Player? get mpvPlayer => _player;

  void _subscribe(Player player) {
    _subscriptions.add(
      player.stream.playing.listen((value) {
        playing = value;
        if (value) completed = false;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.completed.listen((value) {
        completed = value;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.position.listen((value) {
        position = value;
        positionNotifier.value = value;
        if (!firstFrameReady && value > Duration.zero) {
          _confirmFirstFrame(player);
        }
        if (biliStream != null &&
            firstFrameReady &&
            value > Duration.zero &&
            playing &&
            !_readaheadRestored) {
          unawaited(_restoreReadahead());
        }
        if (FirstFrameProfiler.instance.enabled &&
            biliStream != null &&
            firstFrameReady &&
            value > Duration.zero &&
            !_mediaSnapshotRequested) {
          _mediaSnapshotRequested = true;
          unawaited(_recordMpvSnapshot(player));
        }
      }),
    );
    _subscriptions.add(
      player.stream.duration.listen((value) {
        if (value <= Duration.zero) return;
        // A measured M3U8 duration wins over mpv's cache-driven estimates.
        if (knownDuration > Duration.zero) return;
        duration = value;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.buffer.listen((value) {
        buffered = value;
        bufferedNotifier.value = value;
      }),
    );
    _subscriptions.add(
      player.stream.buffering.listen((value) {
        buffering = value;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.volume.listen((value) {
        if (_volumeRamping || _volumeFadingOut) return;
        final lastMpv = _lastAppliedMpvVolume;
        if (lastMpv != null && (value - lastMpv).abs() < 0.25) return;
        final logical = AudioLoudnessNormalizer.logicalFromMpvVolume(
          value,
          currentLoudnessGain,
        );
        volume = logical;
        if (logical > 0) lastNonZeroVolume = logical;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.rate.listen((value) {
        if (_inactive) return;
        if ((rate - value).abs() < 0.001) return;
        rate = value;
        rateNotifier.value = value;
      }),
    );
    _subscriptions.add(
      player.stream.error.listen((message) {
        debugPrint('[anime] mpv error: $message');
        error = '播放出错，请重试或切换线路';
        loading = false;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.log.listen((log) {
        if (_inactive || !identical(_player, player)) return;
        if (!PlayerEngine.isMissingAudioFilterLog(log.text)) return;
        if (!PlayerEngine.supportsAudioDynamicsFilter) return;
        PlayerEngine.disableAudioDynamicsFilter(log.text);
        unawaited(_applyAudioFilter());
        unawaited(_applyEffectiveVolume());
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.videoParams.listen((params) {
        final width = params.w ?? 0;
        final height = params.h ?? 0;
        if (width <= 0 || height <= 0) return;
        _sourceWidth = width;
        _sourceHeight = height;
        final settings = _settings;
        _renderer?.update(
          enabled:
              settings != null &&
              (settings.animeShaderEnabled || settings.rtxVsr),
          sourceWidth: width,
          sourceHeight: height,
          forceUpscale: settings?.forceUpscale ?? false,
        );
        unawaited(_reapplySuperResolution(_streamEpoch));
        if (biliStream == null && !_mediaSnapshotRequested) {
          _mediaSnapshotRequested = true;
          unawaited(_recordMpvSnapshot(player));
        }
        if (!firstFrameReady) _confirmFirstFrame(player);
      }),
    );
  }

  /// Marks the first frame only when mpv is actually decoding [_openedUri].
  ///
  /// External anime streams are loaded with mpv's native `loadfile` (see
  /// [PlayerEngine.openExternalStream]), which bypasses [Player.open]; the
  /// media_kit playlist can therefore be empty or still hold the previous
  /// stream. mpv's own `path` property is authoritative; PGC captures it
  /// during `on_load` instead of querying it from the frame callbacks.
  Future<bool> _isCurrentStream(Player player) async {
    final expected = _openedUri;
    if (expected == null) return false;
    final native = player.platform;
    if (native is NativePlayer) {
      return _confirmedStreamEpoch == _streamEpoch;
    }
    final medias = player.state.playlist.medias;
    return medias.isNotEmpty && _sameStreamUri(medias.first.uri, expected);
  }

  void _bindStreamLoadHook(NativePlayer native) {
    if (_streamLoadSessions[native] == null) {
      // Install once per shared native player. Neither keep an exited session
      // alive nor mutate media_kit's hook list during a running callback.
      native.onLoadHooks.add(() async {
        await _streamLoadSessions[native]?.target?._confirmStreamLoad(native);
      });
    }
    _streamLoadSessions[native] = WeakReference(this);
  }

  Future<void> _confirmStreamLoad(NativePlayer native) async {
    final uri = _openedUri;
    final epoch = _streamEpoch;
    if (uri == null || _inactive || !PlayerEngine.isOwnedBy(this)) {
      return;
    }
    // mpv is waiting for the load hook here, before it starts the decoder.
    final path = await FirstFrameProfiler.instance.timeAsync(
      'anime.confirmStreamLoadPath',
      () => native.getProperty('path', waitForInitialization: false),
    );
    if (epoch == _streamEpoch &&
        !_inactive &&
        PlayerEngine.isOwnedBy(this) &&
        _sameStreamUri(path, uri)) {
      _confirmedStreamEpoch = epoch;
    }
  }

  static bool _sameStreamUri(String actual, String expected) {
    if (actual == expected) return true;
    final left = Uri.tryParse(actual);
    final right = Uri.tryParse(expected);
    return left != null && right != null && left == right;
  }

  void _confirmFirstFrame(Player player) {
    final generation = _loadGeneration;
    final epoch = _streamEpoch;
    unawaited(() async {
      if (!await _isCurrentStream(player)) return;
      if (generation != _loadGeneration ||
          _inactive ||
          firstFrameReady ||
          (biliStream != null && !PlayerEngine.isOwnedBy(this))) {
        return;
      }
      // For autoplay, decoder parameters can arrive while the output is
      // still stalled at position zero. Keep the loading animation until
      // playback actually starts; a paused quality switch has no progress.
      if (biliStream != null && _pgcAutoplay && position <= Duration.zero) {
        return;
      }
      firstFrameReady = true;
      ready = true;
      loading = false;
      if (biliStream == null || (playing && position > Duration.zero)) {
        unawaited(_restoreReadahead());
      }
      _notify();
      if (biliStream == null) {
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 1200), () async {
            if (_inactive || epoch != _streamEpoch) return;
            await _recordMpvSnapshot(player);
          }),
        );
      }
      // The chain is applied before play, but a settings change, a source
      // switch or an mpv hiccup during open must not leave the first frame
      // unprocessed or the texture at the previous size.
      unawaited(_reapplySuperResolution(epoch));
    }());
  }

  /// Profile-only snapshot of the actual mpv pipeline after the first frame.
  Future<void> _recordMpvSnapshot(Player player) async {
    final profiler = FirstFrameProfiler.instance;
    if (!profiler.enabled) return;
    final native = player.platform;
    if (native is! NativePlayer) return;
    Future<String> read(String name) async {
      try {
        return (await native.getProperty(name)).trim();
      } catch (_) {
        return '?';
      }
    }

    final subtitleTracks = player.state.tracks.subtitle
        .where((track) => track.id != 'auto' && track.id != 'no')
        .length;
    profiler.recordMedia(
      videoCodec: await read('video-codec'),
      pixelFormat: await read('video-params/pixelformat'),
      audioCodec: await read('audio-codec-name'),
      hwdecCurrent: await read('hwdec-current'),
      subtitleTracks: subtitleTracks,
      colorMatrix: await read('video-params/colormatrix'),
      gamma: await read('video-params/gamma'),
    );
  }

  /// Re-runs `setSize` and confirms the GLSL chain once per stream epoch.
  Future<void> _reapplySuperResolution(int epoch) async {
    if (_inactive || epoch != _streamEpoch) return;
    if (biliStream != null &&
        (_openedUri == null ||
            (_player?.platform is NativePlayer &&
                _confirmedStreamEpoch != epoch))) {
      return;
    }
    if (_renderReappliedEpoch == epoch) return;
    _renderReappliedEpoch = epoch;
    final profiler = FirstFrameProfiler.instance;
    await profiler.timeAsync('anime.rendererReapply', () async {
      await _renderer?.reapply();
      if (_inactive || epoch != _streamEpoch) return;
      await _syncShaderAfterOpen();
    });
  }

  Future<void> _syncShaderAfterOpen() async {
    final settings = _settings;
    final player = _player;
    if (settings == null || player == null || _inactive) return;
    if (_hasPreparedPgcDecoding(settings)) return;
    final expectedActive = settings.animeShaderEnabled;
    var chainMounted = true;
    if (expectedActive) {
      final mounted = await _shaders.currentChain(player);
      if (mounted != null) chainMounted = mounted.trim().isNotEmpty;
    }
    if (_shaderSignature(settings) == _appliedShaderSignature &&
        PlayerEngine.shaderChainActive == expectedActive &&
        chainMounted) {
      return;
    }
    await _applyShader(settings);
  }

  String _shaderSignature(AppSettings settings) =>
      '${settings.animeShaderEnabled}|${settings.animeShaderTier.name}|'
      '${shaderProfile.name}|${settings.rtxVsr}|${settings.forceUpscale}|'
      '${settings.hardwareDecoding}|${settings.outputDriver.name}|'
      '${danmakuVisible ? 1 : 0}|${tierExplicit ? 1 : 0}';

  bool _hasPreparedPgcDecoding(AppSettings settings) =>
      biliStream != null &&
      _preparedPgcDecoding?.epoch == _streamEpoch &&
      _preparedPgcDecoding?.signature == _shaderSignature(settings) &&
      !PlayerEngine.shaderChainActive &&
      PlayerEngine.isOwnedBy(this);

  Future<void> _restoreReadahead() async {
    if (_readaheadRestored) return;
    _readaheadRestored = true;
    final native = _player?.platform;
    if (biliStream != null && native is NativePlayer) {
      FirstFrameProfiler.instance.mark(
        'pgc_position_advancing',
        detail: 'position=${position.inMilliseconds}ms',
      );
      // A decoded frame can arrive while mpv is still setting up its output.
      // Queue the buffer update so the window can keep handling frames.
      try {
        await native.command(['set', 'demuxer-readahead-secs', '45']);
      } catch (error) {
        debugPrint('[anime-mpv] restore PGC readahead failed: $error');
      }
      return;
    }
    await PlayerEngine.restoreAnimeReadahead();
  }

  Future<void> load(
    AnimeResolvedStream stream, {
    Duration startAt = Duration.zero,
    required AppSettings settings,
    AnimePlaylistSnapshot? playlistSnapshot,
  }) async {
    if (_inactive) return;
    final generation = ++_loadGeneration;
    _loadCancel?.cancel('stream changed');
    final loadCancel = _loadCancel = CancelToken();
    _streamEpoch++;
    _mediaSnapshotRequested = false;
    _settings = settings;
    knownDuration = Duration.zero;
    biliStream = null;
    biliQuality = null;
    _sourceWidth = 0;
    _sourceHeight = 0;
    _adProxy?.dispose();
    _adProxy = null;
    adSkipped = Duration.zero;
    adFilterActive = false;
    loading = true;
    ready = false;
    firstFrameReady = false;
    error = null;
    completed = false;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    duration = Duration.zero;
    buffered = Duration.zero;
    bufferedNotifier.value = Duration.zero;
    _readaheadRestored = false;
    _openedUri = null;
    _notify();
    try {
      final prepared = await HlsAdFilterProxy.prepare(
        stream: stream,
        client: _http,
        enabled: settings.animeSkipAds,
        snapshot: playlistSnapshot,
        verifySsl: stream.verifySsl,
        cancelToken: loadCancel,
      );
      if (generation != _loadGeneration ||
          _inactive ||
          loadCancel.isCancelled) {
        prepared.proxy?.dispose();
        return;
      }
      _adProxy = prepared.proxy;
      adSkipped = prepared.skipped;
      adFilterActive = prepared.proxied;
      final known = stream.knownDuration > Duration.zero
          ? stream.knownDuration
          : prepared.knownDuration;
      knownDuration = known > Duration.zero ? known : Duration.zero;
      if (knownDuration > Duration.zero) duration = knownDuration;
      _notify();
      _openedUri = prepared.url;
      debugPrint(
        '[anime] prepared proxied=${prepared.proxied} '
        'skipped=${prepared.skipped.inMilliseconds}ms url=${prepared.url}',
      );
      if (generation != _loadGeneration ||
          _inactive ||
          loadCancel.isCancelled) {
        return;
      }
      await initialize();
      if (generation != _loadGeneration ||
          _inactive ||
          loadCancel.isCancelled) {
        return;
      }
      final native = _player?.platform;
      if (native is NativePlayer) _bindStreamLoadHook(native);
      await PlayerEngine.openExternalStream(
        owner: this,
        url: prepared.url,
        headers: stream.headers,
        startAt: startAt > Duration.zero ? startAt : null,
        verifySsl: stream.verifySsl,
        isActive: () => !_inactive && !loadCancel.isCancelled,
      );
      if (generation != _loadGeneration ||
          _inactive ||
          loadCancel.isCancelled) {
        return;
      }
      await _applyShader(settings);
      if (generation != _loadGeneration ||
          _inactive ||
          loadCancel.isCancelled) {
        return;
      }
      // Third-party streams carry no loudness metadata; clear any prior PGC gain.
      biliStream = null;
      unawaited(_applyAudioFilter());
      unawaited(_applyEffectiveVolume());
      if (_inactive || loadCancel.isCancelled) return;
      await _player?.play();
    } catch (reason) {
      if (generation != _loadGeneration ||
          _inactive ||
          loadCancel.isCancelled) {
        return;
      }
      _adProxy?.dispose();
      _adProxy = null;
      adFilterActive = false;
      error = '无法播放该线路：$reason';
      loading = false;
      _notify();
    } finally {
      if (identical(_loadCancel, loadCancel)) _loadCancel = null;
    }
  }

  /// Opens a Bilibili PGC DASH pair (video + separate audio) through the
  /// shared mpv engine. The caller supplies the signed PGC playurl headers;
  /// `startAt` is applied after the audio track is mounted so resuming from a
  /// saved position does not drop the first seconds of audio.
  Future<void> loadBiliDash(
    PlaybackStreamInfo info, {
    required Map<String, String> headers,
    required AppSettings settings,
    Duration startAt = Duration.zero,
    Duration knownDuration = Duration.zero,
    bool playWhenReady = true,
  }) async {
    if (_inactive) return;
    final generation = ++_loadGeneration;
    final epoch = ++_streamEpoch;
    bool isCurrent() =>
        !_inactive &&
        generation == _loadGeneration &&
        PlayerEngine.isOwnedBy(this);
    _pgcAutoplay = playWhenReady;
    _mediaSnapshotRequested = false;
    _settings = settings;
    this.knownDuration = knownDuration > Duration.zero
        ? knownDuration
        : Duration.zero;
    biliStream = info;
    biliQuality = info.quality;
    _sourceWidth = 0;
    _sourceHeight = 0;
    _adProxy?.dispose();
    _adProxy = null;
    adSkipped = Duration.zero;
    adFilterActive = false;
    loading = true;
    ready = false;
    firstFrameReady = false;
    error = null;
    completed = false;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    duration = this.knownDuration;
    buffered = Duration.zero;
    bufferedNotifier.value = Duration.zero;
    _readaheadRestored = false;
    _openedUri = null;
    _notify();
    try {
      final video = info.videoFor(info.quality) ?? info.bestVideo;
      final audio = info.bestAudio;
      final videoUrl = video.preferredUrl;
      final audioUrl = audio.preferredUrl;
      final profiler = FirstFrameProfiler.instance;
      await profiler.timeAsync('anime.initialize', initialize);
      if (!isCurrent()) return;
      final player = _player;
      if (player == null) throw StateError('播放器尚未初始化');
      final startupSettings = _settings ?? settings;
      if (!startupSettings.animeShaderEnabled && !startupSettings.rtxVsr) {
        // A synchronous vo/hwdec write can wait for the cold decoder once
        // loadfile has started. Apply these stream-independent settings first.
        final signature = _shaderSignature(startupSettings);
        final applied = await profiler.timeAsync(
          'anime.preparePgcDecoding',
          () => _applyShader(startupSettings),
        );
        if (!isCurrent()) return;
        if (applied && identical(_settings, startupSettings)) {
          _preparedPgcDecoding = (epoch: epoch, signature: signature);
        }
      }
      _openedUri = videoUrl;
      final native = player.platform;
      if (native is NativePlayer) _bindStreamLoadHook(native);
      final opened = await profiler.timeAsync(
        'anime.openBiliDash',
        () => PlayerEngine.openBiliDash(
          player: player,
          videoUrl: videoUrl,
          audioUrl: audioUrl,
          headers: headers,
          startPaused: true,
          startAt: startAt > Duration.zero ? startAt : null,
          useNativeLoad: true,
          isActive: isCurrent,
        ),
      );
      if (!isCurrent()) return;
      if (!opened.audioMounted) {
        error = '音频轨道加载失败';
        loading = false;
        _notify();
        return;
      }
      final currentSettings = _settings ?? settings;
      if (!_hasPreparedPgcDecoding(currentSettings)) {
        await profiler.timeAsync(
          'anime.applyShader',
          () => _applyShader(currentSettings),
        );
      }
      if (!isCurrent()) return;
      unawaited(_applyAudioFilter());
      unawaited(_applyEffectiveVolume());
      if (playWhenReady) {
        await profiler.timeAsync('anime.play', player.play);
      }
    } catch (reason) {
      if (generation != _loadGeneration || _inactive) return;
      error = '无法播放该线路：$reason';
      loading = false;
      _notify();
    }
  }

  Future<bool> _applyShader(AppSettings settings) async {
    final player = _player;
    if (_inactive) return false;
    // The player is created lazily on the first load; the saved preference is
    // applied by that load, so this is a deferred success rather than a
    // failure when the user changes the menu before playback starts.
    if (player == null) return true;
    final profile = settings.animeShaderEnabled
        ? shaderProfile
        : UpscaleProfile.off;
    _renderer?.update(
      enabled: settings.animeShaderEnabled || settings.rtxVsr,
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
      forceUpscale: settings.forceUpscale,
    );
    if (!settings.animeShaderEnabled &&
        !settings.rtxVsr &&
        !PlayerEngine.shaderChainActive) {
      // Default anime path: enhancement starts off. Skip the glsl/fbo/scale
      // batch before play; only keep the decoder preference and clear a stale
      // VSR filter from a previous session.
      try {
        final profiler = FirstFrameProfiler.instance;
        await profiler.timeAsync(
          'anime.applyDecoding',
          () => _shaders.applyDecoding(
            player,
            outputDriver: settings.outputDriver,
            hardwareDecoding: settings.hardwareDecoding,
            upscaling: false,
            preferZeroCopy: true,
          ),
        );
        final native = player.platform;
        if (native is NativePlayer) {
          await profiler.timeAsync(
            'anime.clearVf',
            () => native.command(['set', 'vf', '']),
          );
        }
        if (!_inactive) {
          shaderNotice = null;
          _appliedShaderSignature = _shaderSignature(settings);
        }
        return !_inactive;
      } catch (reason) {
        debugPrint('[anime] decoding fast path failed: $reason');
        return false;
      }
    }
    try {
      final profiler = FirstFrameProfiler.instance;
      final application = await profiler.timeAsync(
        'anime.shaderApply',
        () => _shaders.apply(
          player,
          profile: profile,
          tid: 0,
          tier: settings.animeShaderTier,
          rtxVsr: settings.rtxVsr,
          hardwareDecoding: settings.hardwareDecoding,
          isBangumi: true,
          sourceWidth: _sourceWidth,
          sourceHeight: _sourceHeight,
          viewportWidth:
              ((_renderViewport?.width ?? 0) * _renderDevicePixelRatio).round(),
          viewportHeight:
              ((_renderViewport?.height ?? 0) * _renderDevicePixelRatio)
                  .round(),
          preferZeroCopy: true,
          forceUpscale: settings.forceUpscale,
          danmakuVisible: danmakuVisible,
          tierExplicit: tierExplicit,
        ),
      );
      if (_inactive) return false;
      shaderNotice = application.plan.notice;
      PlayerEngine.shaderChainActive = application.files.isNotEmpty;
      await profiler.timeAsync(
        'anime.applyDecoding',
        () => _shaders.applyDecoding(
          player,
          outputDriver: settings.outputDriver,
          hardwareDecoding: settings.hardwareDecoding,
          upscaling: application.files.isNotEmpty,
          preferZeroCopy: true,
        ),
      );
      if (!_inactive) _appliedShaderSignature = _shaderSignature(settings);
      _scheduleHwdecProbe(
        glslEnabled: application.files.isNotEmpty,
        settings: settings,
      );
      return !_inactive;
    } catch (reason) {
      debugPrint('[anime] shader apply failed: $reason');
      return false;
    }
  }

  void _scheduleHwdecProbe({
    required bool glslEnabled,
    required AppSettings settings,
  }) {
    _hwdecProbeTimer?.cancel();
    if (!glslEnabled ||
        !settings.hardwareDecoding ||
        _hwdecFallbackTried ||
        _shaders.forceCopyHwdec) {
      return;
    }
    final epoch = _streamEpoch;
    _hwdecProbeTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (_inactive || epoch != _streamEpoch) return;
      final player = _player;
      if (player == null) return;
      final native = player.platform;
      if (native is! NativePlayer) return;
      try {
        final current = (await native.getProperty('hwdec-current')).trim();
        var interop = '';
        var dumb = '';
        try {
          interop = (await native.getProperty('hwdec-interop')).trim();
        } catch (_) {}
        try {
          dumb = (await native.getProperty('gpu-dumb-mode')).trim();
        } catch (_) {}
        debugPrint(
          '[anime-render] hwdec-current=$current interop=$interop '
          'dumb=$dumb',
        );
        if (current == 'no' || dumb == 'yes') {
          _hwdecFallbackTried = true;
          _shaders.markCopyFallback('anime current=$current dumb=$dumb');
          await _applyShader(settings);
        }
      } catch (error) {
        debugPrint('[anime-render] hwdec probe failed: $error');
      }
    });
  }

  /// Re-applies the shader/decoding settings to the live mpv instance.
  ///
  /// Returns false when the player is gone or mpv rejected the chain, so the
  /// UI can distinguish a real hot-switch from a silent no-op.
  Future<bool> applySettings(AppSettings settings) {
    _preparedPgcDecoding = null;
    _settings = settings;
    return _applyShader(settings);
  }

  Future<void> togglePlay() async {
    final player = _player;
    if (player == null || _inactive) return;
    if (playing) {
      await player.pause();
    } else {
      await player.play();
    }
  }

  /// Freezes the current frame while a new source/episode is being resolved.
  /// The shared mpv `keep-open` option keeps the last frame visible.
  Future<void> pauseForSwitch() async {
    final player = _player;
    if (player == null || !playing) return;
    try {
      await player.pause();
    } catch (error) {
      debugPrint('[anime] pause before switch failed: $error');
    }
  }

  Future<void> seek(Duration target) async {
    final player = _player;
    if (player == null || _inactive) return;
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    final limit = effectiveDuration;
    if (limit > Duration.zero && clamped > limit) clamped = limit;
    position = clamped;
    positionNotifier.value = clamped;
    await player.seek(clamped);
    _notify();
  }

  Future<void> stepFrame(int direction) async {
    if (direction == 0 || _player == null || _inactive) return;
    if (playing) await _player?.pause();
    await seek(position + const Duration(milliseconds: 40) * direction);
  }

  Future<void> setRate(double value) async {
    if (_inactive) return;
    final next = value.clamp(0.5, 3.0).toDouble();
    if ((rate - next).abs() < 0.001) return;
    // Optimistic local update; mpv speed only (no seek / shader / page notify).
    rate = next;
    rateNotifier.value = next;
    final player = _player;
    if (player == null) return;
    try {
      await player.setRate(next);
    } catch (error) {
      debugPrint('[anime] setRate failed: $error');
    }
  }

  bool get audioDynamicsFilterActive =>
      audioNormalizationEnabled && PlayerEngine.supportsAudioDynamicsFilter;

  LoudnessGainResult get currentLoudnessGain {
    final useFilter =
        audioNormalizationEnabled &&
        PlayerEngine.supportsAudioDynamicsFilter &&
        (biliStream?.volume?.isValid ?? false);
    return AudioLoudnessNormalizer.compute(
      biliStream?.volume,
      enabled: audioNormalizationEnabled,
      target: audioNormalizationTarget,
      hasLimiter: useFilter,
      gainInFilter: useFilter,
    );
  }

  Future<void> _applyAudioFilter() async {
    final player = _player;
    if (player == null || _inactive) return;
    final gain = currentLoudnessGain;
    final filter = AudioLoudnessNormalizer.buildAudioFilterGraph(
      enabled: audioNormalizationEnabled,
      hasMetadata: biliStream?.volume?.isValid ?? false,
      target: audioNormalizationTarget,
      dynamicsSupported: PlayerEngine.supportsAudioDynamicsFilter,
      gainDb: gain.applied ? gain.gainDb : 0.0,
    );
    await PlayerEngine.applySharedAudioFilter(player, filter);
  }

  Future<void> _writeMpvVolume(double logicalVolume) async {
    final player = _player;
    if (player == null || _volumeFadingOut) return;
    final effective = AudioLoudnessNormalizer.effectiveMpvVolume(
      logicalVolume,
      currentLoudnessGain,
    );
    _lastAppliedMpvVolume = effective;
    await player.setVolume(effective);
  }

  Future<void> _applyEffectiveVolume({
    Duration duration = const Duration(milliseconds: 60),
  }) async {
    final player = _player;
    if (player == null || _volumeFadingOut) return;
    final targetMpv = AudioLoudnessNormalizer.effectiveMpvVolume(
      volume,
      currentLoudnessGain,
    );
    final startMpv = _lastAppliedMpvVolume ?? volume;
    if ((startMpv - targetMpv).abs() < 0.1) {
      await _writeMpvVolume(volume);
      return;
    }
    final ramp = ++_volumeRamp;
    _volumeRamping = true;
    const steps = 4;
    try {
      for (var step = 1; step <= steps; step++) {
        if (ramp != _volumeRamp || _volumeFadingOut) return;
        final sample = startMpv + (targetMpv - startMpv) * step / steps;
        _lastAppliedMpvVolume = sample;
        await player.setVolume(sample);
        if (step < steps) {
          await Future<void>.delayed(
            Duration(microseconds: duration.inMicroseconds ~/ steps),
          );
        }
      }
      if (ramp == _volumeRamp && !_volumeFadingOut) {
        _lastAppliedMpvVolume = targetMpv;
        await player.setVolume(targetMpv);
      }
    } catch (error) {
      debugPrint('[anime] loudness volume ramp failed: $error');
    } finally {
      if (ramp == _volumeRamp) _volumeRamping = false;
    }
  }

  Future<void> updateAudioNormalization({
    bool? enabled,
    AudioNormalizationTarget? target,
    bool notifyCallback = false,
  }) async {
    final nextEnabled = enabled ?? audioNormalizationEnabled;
    final nextTarget = target ?? audioNormalizationTarget;
    if (nextEnabled == audioNormalizationEnabled &&
        nextTarget == audioNormalizationTarget) {
      return;
    }
    final enabledChanged = nextEnabled != audioNormalizationEnabled;
    final targetChanged = nextTarget != audioNormalizationTarget;
    audioNormalizationEnabled = nextEnabled;
    audioNormalizationTarget = nextTarget;
    if (notifyCallback) {
      if (enabledChanged) onAudioNormalizationChanged?.call(nextEnabled);
      if (targetChanged) onAudioNormalizationTargetChanged?.call(nextTarget);
    }
    _notify();
    await _applyAudioFilter();
    await _applyEffectiveVolume();
  }

  void _applyUserVolume(double next) {
    volume = next;
    if (next > 0) {
      muted = false;
      lastNonZeroVolume = next;
    } else {
      muted = true;
    }
  }

  Future<void> setVolume(double value, {bool immediate = false}) async {
    if (_volumeFadingOut) return;
    final next = value.clamp(0, 100).toDouble();
    _volumeRamp++;
    _volumeRamping = false;
    _applyUserVolume(next);
    await _writeMpvVolume(next);
    _notify();
    onVolumeUserChanged?.call(lastNonZeroVolume, muted, immediate);
  }

  Future<void> setVolumeSmooth(
    double value, {
    Duration duration = const Duration(milliseconds: 60),
  }) async {
    if (_volumeFadingOut) return;
    final target = value.clamp(0, 100).toDouble();
    final player = _player;
    final gain = currentLoudnessGain;
    final startMpv =
        _lastAppliedMpvVolume ??
        AudioLoudnessNormalizer.effectiveMpvVolume(volume, gain);
    final targetMpv = AudioLoudnessNormalizer.effectiveMpvVolume(target, gain);
    final ramp = ++_volumeRamp;
    _applyUserVolume(target);
    _notify();
    onVolumeUserChanged?.call(lastNonZeroVolume, muted, true);
    if (player == null || (startMpv - targetMpv).abs() < 0.01) {
      if (ramp == _volumeRamp) _volumeRamping = false;
      return;
    }
    _volumeRamping = true;
    const steps = 4;
    try {
      for (var step = 1; step <= steps; step++) {
        if (ramp != _volumeRamp) return;
        final sample = startMpv + (targetMpv - startMpv) * step / steps;
        _lastAppliedMpvVolume = sample;
        await player.setVolume(sample);
        if (step < steps) {
          await Future<void>.delayed(
            Duration(microseconds: duration.inMicroseconds ~/ steps),
          );
        }
      }
      if (ramp == _volumeRamp) {
        _lastAppliedMpvVolume = targetMpv;
        await player.setVolume(targetMpv);
      }
    } catch (error) {
      debugPrint('[anime] volume ramp failed: $error');
    } finally {
      if (ramp == _volumeRamp) _volumeRamping = false;
    }
  }

  Future<bool> toggleMute() async {
    if (!muted && volume > 0) {
      lastNonZeroVolume = volume;
      await setVolumeSmooth(0);
      return true;
    }
    await setVolumeSmooth(lastNonZeroVolume > 0 ? lastNonZeroVolume : 80);
    return false;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _exiting = true;
    _hwdecProbeTimer?.cancel();
    _loadGeneration++;
    _loadCancel?.cancel('player_dispose');
    _loadCancel = null;
    _adProxy?.dispose();
    _adProxy = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _renderer?.dispose();
    _renderer = null;
    _player = null;
    biliStream = null;
    _settings = null;
    onVolumeUserChanged = null;
    onAudioNormalizationChanged = null;
    onAudioNormalizationTargetChanged = null;
    _preparedPgcDecoding = null;
    positionNotifier.dispose();
    bufferedNotifier.dispose();
    rateNotifier.dispose();
    // The page already paused on exit; unload the stream and restore base
    // network options so no audio or buffered work survives route teardown.
    unawaited(PlayerEngine.suspend(this, restoreBaseNetwork: true));
    super.dispose();
  }
}
