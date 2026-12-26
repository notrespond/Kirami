import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show
        ValueListenable,
        ValueNotifier,
        debugPrint,
        kReleaseMode,
        visibleForTesting;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../../utils/first_frame_profiler.dart';
import '../storage/app_storage.dart';
import 'player_video_output.dart';

/// Owns the single libmpv instance used by the video player.
///
/// The Flutter texture is expensive to create and is tied to the underlying
/// mpv context. Keeping it alive across player pages means closing a video
/// only unloads the stream (`stop`) while reopening reuses the same texture.
abstract final class PlayerEngine {
  static Player? _player;
  static VideoController? _controller;
  static PlayerVideoOutput? _videoOutput;
  static Future<Player>? _initializing;
  static Future<void>? _mediaKitReady;
  static WeakReference<Object>? _owner;
  static int _ownershipEpoch = 0;
  static bool _hasLoadedStream = false;
  static bool _configured = false;
  static bool _animeNetworkProfileActive = false;
  static bool _shaderChainActive = false;
  static bool _shaderUsedSinceCreate = false;
  static bool _capabilitiesProbed = false;
  static bool _supportsLoadfileIndex = false;
  static bool _supportsAudioDynamicsFilter = false;
  static final ValueNotifier<bool> _audioDynamicsSupported =
      ValueNotifier<bool>(false);
  static String? _mpvVersion;
  static String _appliedAudioFilter = '';

  /// Always-mounted pitch-correction filter. Keeping `scaletempo2` in the
  /// user filter chain makes mpv set its speed dynamically instead of
  /// inserting/removing the auto `scaletempo2` filter when crossing 1.0x,
  /// which would recreate the audio chain and trigger a refresh seek.
  static const String residentAudioFilter = 'scaletempo2';

  /// libmpv audio/video clock options applied once per engine instance.
  /// `video-sync=audio` keeps the audio clock authoritative so speed changes
  /// only update the mounted `scaletempo2` filter.
  @visibleForTesting
  static const Map<String, String> audioPipelineOptions = <String, String>{
    'audio-pitch-correction': 'yes',
    'audio-buffer': '0.1',
    'video-sync': 'audio',
    'af': residentAudioFilter,
  };
  static Timer? _idleReleaseTimer;
  static Future<void>? _disposing;

  static const Duration shaderIdleReleaseDelay = Duration(seconds: 5);
  static const Duration defaultIdleReleaseDelay = Duration(seconds: 30);

  @visibleForTesting
  static Duration? shaderIdleReleaseDelayOverrideForTesting;

  @visibleForTesting
  static Duration? defaultIdleReleaseDelayOverrideForTesting;

  @visibleForTesting
  static Future<void> Function()? onDisposeForTesting;

  static bool get shaderChainActive => _shaderChainActive;
  static set shaderChainActive(bool value) {
    _shaderChainActive = value;
    if (value) _shaderUsedSinceCreate = true;
  }

  static bool get hasPendingIdleRelease => _idleReleaseTimer?.isActive ?? false;
  static bool get supportsLoadfileIndex => _supportsLoadfileIndex;
  static bool get supportsAudioDynamicsFilter => _supportsAudioDynamicsFilter;

  /// Read-only listenable that fires when capability probing or a runtime
  /// filter error settles whether libavfilter audio dynamics are available.
  static ValueListenable<bool> get audioDynamicsSupportedListenable =>
      _audioDynamicsSupported;
  static String? get mpvVersion => _mpvVersion;

  static void _setAudioDynamicsSupported(bool value) {
    _supportsAudioDynamicsFilter = value;
    if (_audioDynamicsSupported.value != value) {
      _audioDynamicsSupported.value = value;
    }
  }

  /// Parses `mpv-version` text and returns true when the 4-argument `loadfile`
  /// signature (`loadfile <url> <flags> <index> <options>`) is required/supported
  /// (mpv >= 0.38).
  @visibleForTesting
  static bool parseSupportsLoadfileIndex(String versionText) {
    final match = RegExp(r'mpv\s+v?(\d+)\.(\d+)').firstMatch(versionText);
    if (match == null) return false;
    final major = int.tryParse(match.group(1) ?? '') ?? 0;
    final minor = int.tryParse(match.group(2) ?? '') ?? 0;
    return major > 0 || minor >= 38;
  }

  /// Probes the loaded `libmpv` runtime once for version-dependent command
  /// syntax and `libavfilter` audio dynamics support.
  static Future<void> probeCapabilities(NativePlayer native) async {
    if (_capabilitiesProbed) return;
    _capabilitiesProbed = true;
    try {
      final version = (await native.getProperty('mpv-version')).trim();
      _mpvVersion = version.isEmpty ? null : version;
      _supportsLoadfileIndex = parseSupportsLoadfileIndex(version);
      var config = '';
      try {
        config = (await native.getProperty('mpv-configuration')).trim();
      } catch (_) {}
      _setAudioDynamicsSupported(
        _supportsLoadfileIndex && !config.contains('disable-filters'),
      );
      if (!kReleaseMode) {
        debugPrint(
          '[player] libmpv=$version loadfileIndex=$_supportsLoadfileIndex '
          'audioDynamics=$_supportsAudioDynamicsFilter',
        );
      }
    } catch (error) {
      _setAudioDynamicsSupported(false);
      debugPrint('[player] probeCapabilities failed: $error');
    }
  }

  /// Disables `libavfilter` dynamic audio filters after a runtime filter-graph
  /// error so subsequent calls gracefully fall back to static EBU R128.
  static void disableAudioDynamicsFilter(String reason) {
    if (!_supportsAudioDynamicsFilter) return;
    _setAudioDynamicsSupported(false);
    _appliedAudioFilter = '';
    debugPrint('[player] disabled audio dynamics filter: $reason');
  }

  /// Composes the resident `scaletempo2` filter with an optional loudness
  /// filter graph so user-triggered loudness changes never drop the tempo
  /// filter and speed changes never rebuild the audio chain.
  @visibleForTesting
  static String composeSharedAudioFilter(String loudnessFilter) {
    final normalized = loudnessFilter.trim();
    if (normalized.isEmpty) return residentAudioFilter;
    if (normalized == residentAudioFilter ||
        normalized.endsWith(',$residentAudioFilter')) {
      return normalized;
    }
    // Keep `scaletempo2` last so loudness filters (including `lavfi`) see
    // 1.0x input frames; mpv's output chain sets speed on the last user
    // filter that accepts it, avoiding lavfi's "speed changing filters
    // before libavfilter" desync warning.
    if (normalized.startsWith('$residentAudioFilter,')) {
      final rest = normalized.substring(residentAudioFilter.length + 1);
      return rest.isEmpty ? residentAudioFilter : '$rest,$residentAudioFilter';
    }
    return '$normalized,$residentAudioFilter';
  }

  /// Applies [filter] to mpv's `af` chain only when it differs from the last
  /// mounted value, preventing unnecessary pipeline resets and audio pops.
  static Future<void> applySharedAudioFilter(
    Player player,
    String filter,
  ) async {
    final composed = composeSharedAudioFilter(filter);
    if (_appliedAudioFilter == composed) return;
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'af', composed]);
      _appliedAudioFilter = composed;
      if (!kReleaseMode) {
        debugPrint('[audio] af=$composed');
      }
    } catch (error) {
      if (composed == filter) {
        debugPrint('[audio] apply af failed: $error');
        return;
      }
      // Unknown/failed resident filter: keep the old loudness-only behavior.
      try {
        await native.command(['set', 'af', filter]);
        _appliedAudioFilter = filter;
        if (!kReleaseMode) {
          debugPrint('[audio] af=${filter.isEmpty ? "(off)" : filter}');
        }
      } catch (fallbackError) {
        debugPrint('[audio] apply af failed: $fallbackError');
      }
    }
  }

  /// Watches mpv logs for missing `libavfilter` audio filter errors and
  /// triggers graceful fallback once.
  static bool isMissingAudioFilterLog(String text) =>
      text.contains("No such filter: 'dynaudnorm'") ||
      text.contains("No such filter: 'acompressor'") ||
      text.contains("No such filter: 'alimiter'");

  @visibleForTesting
  static void resetCapabilitiesForTesting({
    bool supportsLoadfileIndex = false,
    bool supportsAudioDynamicsFilter = false,
  }) {
    _capabilitiesProbed = false;
    _supportsLoadfileIndex = supportsLoadfileIndex;
    _setAudioDynamicsSupported(supportsAudioDynamicsFilter);
    _mpvVersion = null;
    _appliedAudioFilter = '';
  }

  /// Keeps the last external [Media] alive so media_kit's `on_load` hook can
  /// re-apply its HTTP headers. The hook looks the header map up by URI in
  /// media_kit's process-wide [Media.cache]; dropping this reference lets the
  /// finalizer evict the entry before mpv finishes loading.
  static Media? _externalMedia;

  static Object? get _currentOwner => _owner?.target;

  static Player? get player => _player;
  static VideoController? get videoController => _controller;
  static bool get hasPlayer => _player != null;
  static bool get hasVideoController => _controller != null;
  static bool get hasOwner => _currentOwner != null;
  static String? get ownerRuntimeType => _currentOwner?.runtimeType.toString();
  static bool get hasExternalMedia => _externalMedia != null;

  /// Loads libmpv on first use instead of blocking `main()`.
  ///
  /// `MediaKit.ensureInitialized()` opens the 29 MB `libmpv-2.dll`
  /// synchronously. On Windows that can stall the first frame for seconds while
  /// antivirus scans the binary, so the window is now shown before this work
  /// starts. Every player entry point awaits this idempotent future first.
  static Future<void> ensureMediaKitReady() {
    final existing = _mediaKitReady;
    if (existing != null) return existing;
    final future = Future<void>.sync(() {
      final watch = Stopwatch()..start();
      MediaKit.ensureInitialized();
      if (!kReleaseMode) {
        debugPrint('[startup] media-kit ${watch.elapsedMilliseconds}ms');
      }
    });
    _mediaKitReady = future;
    // A failed load must stay retryable rather than poisoning every later call.
    unawaited(
      future.catchError((Object _) {
        if (identical(_mediaKitReady, future)) _mediaKitReady = null;
      }),
    );
    return future;
  }

  static Future<Player> ensureInitialized(Object owner) async {
    _cancelIdleRelease();
    if (!identical(_currentOwner, owner)) {
      _owner = WeakReference(owner);
      _ownershipEpoch++;
    }
    final pendingDispose = _disposing;
    if (pendingDispose != null) await pendingDispose;
    final existing = _player;
    if (existing != null && _configured) return existing;
    await ensureMediaKitReady();
    return _initializing ??= _create();
  }

  /// Takes ownership of the shared engine. When [stopPrevious] is true, a
  /// stream started by another page (or still winding down) is unloaded first
  /// so it cannot keep playing audio behind the new page.
  static Future<Player> acquire(
    Object owner, {
    bool stopPrevious = false,
  }) async {
    final previous = _currentOwner;
    final shouldStop =
        stopPrevious &&
        (_hasLoadedStream || (previous != null && !identical(previous, owner)));
    final player = await ensureInitialized(owner);
    final epoch = _ownershipEpoch;
    if (shouldStop &&
        _ownershipEpoch == epoch &&
        identical(_currentOwner, owner)) {
      _hasLoadedStream = false;
      _externalMedia = null;
      try {
        await player.stop();
      } catch (error) {
        debugPrint('[player] stop before acquire failed: $error');
      }
    }
    return player;
  }

  /// mpv options used only while playing external anime streams. They are
  /// applied before `loadfile` and restored before Bilibili playback so the
  /// shared libmpv instance cannot leak them into the main player.
  static const _animeNetworkOptions = <String, String>{
    'http-proxy': '',
    'network-timeout': '15',
    'cache': 'yes',
    'demuxer-max-bytes': '67108864',
    'demuxer-max-back-bytes': '16777216',
    'demuxer-readahead-secs': '30',
    'hls-bitrate': 'max',
    'force-seekable': 'yes',
  };

  static const _baseNetworkOptions = <String, String>{
    'http-proxy': '',
    'network-timeout': '10',
    'cache': 'yes',
    'demuxer-max-bytes': '33554432',
    'demuxer-max-back-bytes': '16777216',
    'demuxer-readahead-secs': '12',
    'hls-bitrate': 'max',
    'force-seekable': 'no',
  };

  static const _animeStreamLavfOptions =
      'reconnect=1,reconnect_streamed=1,'
      'reconnect_on_network_error=1,reconnect_delay_max=4,'
      'multiple_requests=1';

  /// Neutral values matching FFmpeg/mpv defaults. A whole-property set is more
  /// reliable than `change-list ... clr` for key/value lists in the bundled
  /// mpv: the readback probe showed the old keys surviving `clr`.
  ///
  /// Deliberately no `verify` / `tls-verify` here: the bundled mpv rejects
  /// Bilibili HTTPS playback when `tls-verify=yes` is written at runtime, and
  /// the default is already the secure behavior.
  static const _baseStreamLavfOptions =
      'reconnect=0,reconnect_streamed=0,'
      'reconnect_on_network_error=0,reconnect_delay_max=10,'
      'multiple_requests=0';

  static const _baseDemuxerLavfOptions = 'http_persistent=1';

  /// Applies the anime network/buffer profile and returns the values mpv
  /// actually reports back.
  ///
  /// `media_kit`'s `setProperty` ignores libmpv's return code, so a try/catch
  /// alone cannot prove an option took effect. The readback is the evidence.
  ///
  /// [verifySsl] follows the source's measured certificate state. When false,
  /// the FFmpeg URL-layer `verify=0` is appended for this external stream
  /// only. We deliberately do not write mpv's `tls-verify` property: the
  /// bundled mpv fails Bilibili HTTPS playback when it is set at runtime, and
  /// the secure default is already what Bilibili needs.
  static Future<Map<String, String>> applyAnimeNetworkProfile({
    bool verifySsl = true,
    bool readBack = true,
  }) async {
    final native = _player?.platform;
    if (native is! NativePlayer) return const {};
    _animeNetworkProfileActive = true;
    for (final entry in _animeNetworkOptions.entries) {
      await _setProperty(native, entry.key, entry.value);
    }
    await _setProperty(native, 'stream-lavf-o', _animeStreamLavfOptions);
    // `reconnect_on_http_error` is itself a comma-separated list. Writing it
    // through the `-set` syntax would split `4xx,5xx` into two list items, so
    // use `change-list ... append`, whose value is not parsed for commas.
    await _command(native, [
      'change-list',
      'stream-lavf-o',
      'append',
      'reconnect_on_http_error=4xx,5xx',
    ]);
    if (!verifySsl) {
      await _command(native, [
        'change-list',
        'stream-lavf-o',
        'append',
        'verify=0',
      ]);
    }
    await _setProperty(native, 'demuxer-lavf-o', 'http_persistent=1');
    if (!readBack) return const {};
    final snapshot = await readNetworkProfile();
    for (final entry in snapshot.entries) {
      debugPrint('[anime-mpv] ${entry.key}=${entry.value}');
    }
    return snapshot;
  }

  /// Restores the values used by the main Bilibili player and other pages.
  static Future<void> restoreBaseNetworkProfile() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    _animeNetworkProfileActive = false;
    final profiler = FirstFrameProfiler.instance;
    for (final entry in _baseNetworkOptions.entries) {
      await profiler.timeAsync(
        'mpv.restore.${entry.key}',
        () => _setProperty(native, entry.key, entry.value),
      );
    }
    await profiler.timeAsync(
      'mpv.restore.stream-lavf-o',
      () => _setProperty(native, 'stream-lavf-o', _baseStreamLavfOptions),
    );
    await profiler.timeAsync(
      'mpv.restore.demuxer-lavf-o',
      () => _setProperty(native, 'demuxer-lavf-o', _baseDemuxerLavfOptions),
    );
  }

  static Future<Map<String, String>> readNetworkProfile() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return const {};
    final values = <String, String>{};
    for (final name in const [
      'http-proxy',
      'network-timeout',
      'cache',
      'demuxer-max-bytes',
      'demuxer-max-back-bytes',
      'demuxer-readahead-secs',
      'hls-bitrate',
      'force-seekable',
      'tls-verify',
      'stream-lavf-o',
      'demuxer-lavf-o',
    ]) {
      try {
        values[name] = await native.getProperty(name);
      } catch (error) {
        debugPrint('[anime-mpv] read $name failed: $error');
      }
    }
    return values;
  }

  static Future<void> _setProperty(
    NativePlayer native,
    String name,
    String value,
  ) async {
    try {
      await native.command(['set', name, value]);
    } catch (error) {
      debugPrint('[anime-mpv] set $name failed: $error');
    }
  }

  static Future<void> _command(
    NativePlayer native,
    List<String> command,
  ) async {
    try {
      await native.command(command);
    } catch (error) {
      debugPrint('[anime-mpv] command ${command.first} failed: $error');
    }
  }

  static bool isOwnedBy(Object owner) => identical(_currentOwner, owner);

  @visibleForTesting
  static void setOwnerForTesting(
    Object? owner, {
    bool hasLoadedStream = false,
  }) {
    _owner = owner == null ? null : WeakReference(owner);
    _ownershipEpoch++;
    _hasLoadedStream = hasLoadedStream;
    _externalMedia = null;
  }

  @visibleForTesting
  static void setPlayerForTesting(Player? player, {bool configured = true}) {
    _player = player;
    _controller = null;
    _videoOutput = null;
    _configured = player != null && configured;
  }

  /// Replaces the shared engine's video output with a fresh lightweight
  /// controller at [width] x [height] while keeping the same [Player] and
  /// playback position (used when entering/leaving mini-PiP).
  static Future<VideoController?> replaceVideoOutput({
    int? width,
    int? height,
  }) async {
    final output = _videoOutput;
    if (output == null || _player == null) {
      throw StateError('shared video output is unavailable');
    }
    final binding = await output.replace(width: width, height: height);
    if (binding == null || !output.isCurrentGeneration(binding.generation)) {
      // A newer lifecycle operation (for example audio-only detach) superseded
      // this replacement. Never publish a stale controller.
      return null;
    }
    _controller = binding.controller;
    return binding.controller;
  }

  static int? get videoOutputGeneration => _videoOutput?.generation;

  @visibleForTesting
  static void setVideoOutputForTesting(PlayerVideoOutput? output) {
    _videoOutput = output;
    _controller = output?.controller;
  }

  /// Detaches the shared engine's VideoController (freeing its render context
  /// and FBO pools) while keeping the Player alive for audio playback.
  static Future<void> detachVideoOutput() async {
    final output = _videoOutput;
    if (output == null) return;
    await output.detach();
    if (!output.attached) _controller = null;
  }

  static bool get hasAttachedVideoOutput => _videoOutput?.attached ?? false;

  /// Whether the shared engine has a real controller attachment that can be
  /// detached/replaced (false for seeded test engines without a controller).
  static bool get canManageVideoOutput =>
      _videoOutput != null && _player != null;

  static Future<void> restoreAnimeReadahead() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'demuxer-readahead-secs', '30']);
      debugPrint('[anime-mpv] readahead=30s (playback)');
    } catch (error) {
      debugPrint('[anime-mpv] restore anime readahead failed: $error');
    }
  }

  /// Opens an external HLS/MP4 stream. The shared mpv instance can retain
  /// audio tracks and header fields from a previous Bilibili DASH stream, so
  /// both are cleared before every external open.
  ///
  /// On libmpv platforms the stream is loaded with native mpv commands instead
  /// of [Player.open]. media_kit 1.2.6 always writes the playlist to
  /// `%TEMP%\<uuid>` inside `Player.open`
  /// (`media_kit/.../native/player/real.dart:195` → `TempFile.create()`), which
  /// Windows can reject with `PathAccessException (errno=5)` when security
  /// software or ACLs deny the temp directory. `loadfile` keeps the playlist in
  /// memory, so no temporary file is created.
  static Future<void> openExternalStream({
    required Object owner,
    required String url,
    Map<String, String> headers = const {},
    Duration? startAt,
    bool verifySsl = true,
    bool Function()? isActive,
  }) async {
    bool active() => isActive?.call() ?? true;
    final player = await acquire(owner, stopPrevious: true);
    if (!active() || !isOwnedBy(owner)) return;
    await applyAnimeNetworkProfile(
      verifySsl: verifySsl,
      readBack: FirstFrameProfiler.instance.enabled,
    );
    if (!active() || !isOwnedBy(owner)) return;
    final native = player.platform;
    if (native is! NativePlayer) {
      // Only platforms without libmpv (e.g. web) need [Media]; that path may
      // still write media_kit's temporary playlist file.
      if (!active() || !isOwnedBy(owner)) return;
      _hasLoadedStream = true;
      await player.open(
        Media(url, httpHeaders: headers, start: startAt),
        play: false,
      );
      return;
    }

    try {
      await native.command(['change-list', 'audio-files', 'clr', '']);
    } catch (error) {
      debugPrint('[player] clearing external audio tracks failed: $error');
    }
    if (!active() || !isOwnedBy(owner)) return;
    try {
      for (final command in externalHeaderCommands(headers)) {
        await native.command(command);
      }
    } catch (error) {
      // Opening without Referer/User-Agent would fail with an HTTP error that
      // is harder to diagnose, so surface the real command failure instead.
      throw StateError('设置播放请求头失败：$error');
    }
    if (!active() || !isOwnedBy(owner)) return;
    // media_kit's `on_unload` hook clears http-header-fields when the previous
    // stream is replaced; its `on_load` hook re-applies them from the cached
    // [Media] for the newly loaded URI. Keep this reference alive until the
    // next external open so the headers survive the swap.
    _externalMedia = Media(url, httpHeaders: Map<String, String>.of(headers));
    try {
      // `start` is a per-file option. It is set here as well as passed to
      // `loadfile` below because media_kit's `on_unload` hook resets it while
      // replacing the previous stream.
      final startSeconds = _startSeconds(startAt);
      await native.command(['set', 'start', startSeconds ?? 'none']);
      await native.command(['set', 'demuxer-readahead-secs', '0']);
      // Mirrors `Player.open(..., play: false)`; the caller starts playback
      // after the shader chain is configured.
      await native.command(['set', 'pause', 'yes']);
    } catch (error) {
      debugPrint('[player] external stream setup failed: $error');
      rethrow;
    }
    if (!active() || !isOwnedBy(owner)) {
      _externalMedia = null;
      return;
    }
    _hasLoadedStream = true;
    await native.command(loadFileCommand(url, startAt));
  }

  /// Opens a Bilibili DASH pair (video + separate audio) on the shared mpv.
  ///
  /// This is the verified UGC path extracted from `PlayerSession`, also used
  /// by the PGC/看番 player so both players mount `audio-add` immediately
  /// after `open()` and restore the main-player network profile.
  static Future<({bool inline, bool audioMounted})> openBiliDash({
    required Player player,
    required String videoUrl,
    required String audioUrl,
    required Map<String, String> headers,
    bool startPaused = false,
    Duration? startAt,
    bool useNativeLoad = false,
    bool Function()? isActive,
  }) async {
    bool active() => isActive?.call() ?? true;
    if (!active()) return (inline: true, audioMounted: false);
    _externalMedia = null;
    final profiler = FirstFrameProfiler.instance;
    if (_animeNetworkProfileActive) {
      await profiler.timeAsync(
        'mpv.openBiliDash.restoreBaseNetworkProfile',
        restoreBaseNetworkProfile,
      );
    }
    final native = player.platform;
    if (native is! NativePlayer) {
      if (!active()) return (inline: true, audioMounted: false);
      _hasLoadedStream = true;
      await profiler.timeAsync(
        'mpv.openBiliDash.playerOpen.nonNative',
        () => player.open(
          Media(videoUrl, httpHeaders: headers, start: startAt),
          play: !startPaused,
        ),
      );
      return (inline: true, audioMounted: true);
    }

    try {
      await profiler.timeAsync(
        'mpv.openBiliDash.readahead0',
        () => native.command(['set', 'demuxer-readahead-secs', '0']),
      );
      if (!kReleaseMode) {
        debugPrint('[player] readahead=0s (startup)');
      }
    } catch (error) {
      debugPrint('[player] fast-start readahead failed: $error');
    }
    var inline = true;
    if (useNativeLoad) {
      // PGC pages attach a separate audio track immediately after loadfile;
      // bypass media_kit's temporary playlist path, which is the same path the
      // external anime player already uses successfully on Windows.
      inline = false;
      try {
        await profiler.timeAsync(
          'mpv.openBiliDash.clearAudioTracks',
          () => native.command(['change-list', 'audio-files', 'clr', '']),
        );
      } catch (error) {
        debugPrint('[player] clearing PGC audio tracks failed: $error');
      }
      try {
        await profiler.timeAsync('mpv.openBiliDash.httpHeaders', () async {
          for (final command in externalHeaderCommands(headers)) {
            await native.command(command);
          }
        });
      } catch (error) {
        debugPrint('[player] PGC header setup failed: $error');
      }
      // Pause before loadfile, when the core can still reply without waiting
      // for the new decoder. This also updates media_kit's public play state.
      await profiler.timeAsync('mpv.openBiliDash.pause', player.pause);
      if (!active()) return (inline: false, audioMounted: false);
      _hasLoadedStream = true;
      await profiler.timeAsync(
        'mpv.openBiliDash.loadfile',
        () => native.command(loadFileCommand(videoUrl, startAt)),
      );
    } else {
      if (!active()) return (inline: true, audioMounted: false);
      _hasLoadedStream = true;
      final startSeconds = _startSeconds(startAt);
      try {
        await native.command(['set', 'start', startSeconds ?? 'none']);
      } catch (error) {
        debugPrint('[player] dash start option failed: $error');
      }
      try {
        await profiler.timeAsync(
          'mpv.openBiliDash.playerOpen',
          () => player.open(
            Media(videoUrl, httpHeaders: headers, start: startAt),
            play: !startPaused,
          ),
        );
      } on PathAccessException {
        inline = false;
        if (!active()) return (inline: false, audioMounted: false);
        for (final command in externalHeaderCommands(headers)) {
          await native.command(command);
        }
        _hasLoadedStream = true;
        await native.command(loadFileCommand(videoUrl, startAt));
      }
      try {
        for (final command in externalHeaderCommands(headers)) {
          await native.command(command);
        }
      } catch (error) {
        debugPrint('[player] http header update failed: $error');
      }
    }
    if (!active()) return (inline: inline, audioMounted: false);
    var audioMounted = true;
    try {
      await profiler.timeAsync(
        'mpv.openBiliDash.audioAdd',
        () => native.command(['audio-add', audioUrl, 'select']),
      );
    } catch (error) {
      audioMounted = false;
      debugPrint('[player] audio-add failed: $error');
    }
    if (startAt != null && startAt > Duration.zero && !useNativeLoad) {
      if (player.state.duration <= Duration.zero) {
        try {
          await player.stream.duration
              .firstWhere((value) => value > Duration.zero)
              .timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      if (active() &&
          (player.state.position - startAt).abs() >
              const Duration(seconds: 2)) {
        try {
          await profiler.timeAsync(
            'mpv.openBiliDash.seek',
            () => player.seek(startAt),
          );
        } catch (error) {
          debugPrint('[player] initial DASH seek failed: $error');
        }
      }
    }
    if (startPaused && !useNativeLoad) {
      await profiler.timeAsync('mpv.openBiliDash.pauseAfter', player.pause);
    } else if (!startPaused && !inline && active()) {
      await profiler.timeAsync('mpv.openBiliDash.play', player.play);
    }
    return (inline: inline, audioMounted: audioMounted);
  }

  /// mpv `change-list` commands that replace the shared engine's HTTP headers.
  @visibleForTesting
  static List<List<String>> externalHeaderCommands(
    Map<String, String> headers,
  ) {
    final keyPattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");
    bool safeValue(String v) =>
        !v.contains('\r') && !v.contains('\n') && !v.contains('\u0000');
    return [
      ['change-list', 'http-header-fields', 'clr', ''],
      for (final entry in headers.entries)
        if (keyPattern.hasMatch(entry.key.trim()) && safeValue(entry.value))
          [
            'change-list',
            'http-header-fields',
            'append',
            '${entry.key.trim()}: ${entry.value}',
          ],
    ];
  }

  /// `loadfile` command compatible with both legacy mpv 0.36 (3-arg form) and
  /// mpv >= 0.38 (4-arg form with insertion index `-1` before per-file options).
  @visibleForTesting
  static List<String> loadFileCommand(
    String url,
    Duration? startAt, {
    bool? useInsertIndex,
  }) {
    final seconds = _startSeconds(startAt);
    if (seconds == null) return ['loadfile', url];
    final withIndex = useInsertIndex ?? _supportsLoadfileIndex;
    if (withIndex) {
      return ['loadfile', url, 'replace', '-1', 'start=$seconds'];
    }
    return ['loadfile', url, 'replace', 'start=$seconds'];
  }

  static String? _startSeconds(Duration? startAt) {
    if (startAt == null || startAt <= Duration.zero) return null;
    return (startAt.inMilliseconds / 1000).toStringAsFixed(3);
  }

  /// Restores the normal readahead window after an external stream's first
  /// frame, matching the Bilibili player path.
  static Future<void> restoreReadahead() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'demuxer-readahead-secs', '12']);
    } catch (_) {}
  }

  /// Creates the shared Player/VideoController once after the app's first
  /// frame. Opening the first video then reuses a warm mpv and texture instead
  /// of paying engine/GPU-context setup on the click path.
  ///
  /// The short delay leaves the first frame's raster work and the home feed
  /// request alone; libmpv loading no longer competes with window painting.
  static Future<void> warmUp() async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (_currentOwner != null || _disposing != null) return;
    try {
      if (_player != null && _configured) {
        if (!kReleaseMode) {
          debugPrint('[player] engine already warm');
        }
        return;
      }
      // Warm-up must never claim `_owner`: a player page may have started
      // within the 600 ms delay. Stealing ownership here would make that
      // page's `suspend(this)` silently skip `stop()` on exit and leave the
      // audio playing in the background.
      await ensureMediaKitReady();
      if (_disposing != null) await _disposing;
      await (_initializing ??= _create());
      if (!kReleaseMode) {
        debugPrint('[player] engine warmed');
      }
    } catch (error) {
      debugPrint('[player] warmup failed: $error');
    }
  }

  static Future<Player> _create() async {
    try {
      _cancelIdleRelease();
      final pendingDispose = _disposing;
      if (pendingDispose != null) await pendingDispose;
      _shaderUsedSinceCreate = false;
      final player = Player(
        configuration: const PlayerConfiguration(
          title: 'Kirami',
          bufferSize: 32 * 1024 * 1024,
          // Release builds must not emit per-frame/per-command mpv logs:
          // redirected stdout/console writes can stall the Dart UI thread.
          logLevel: MPVLogLevel.error,
        ),
      );
      _player = player;
      _videoOutput = PlayerVideoOutput(player);
      _controller = _videoOutput!.attach();
      await _configure(player);
      _configured = true;
      return player;
    } finally {
      _initializing = null;
    }
  }

  static Future<void> _configure(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      final root = await AppStorage.resolveRoot();
      final cacheDir = Directory(p.join(root.path, 'mpv_shader_cache'));
      await cacheDir.create(recursive: true);
      await native.command([
        'set',
        'gpu-shader-cache-dir',
        cacheDir.path.replaceAll('\\', '/'),
      ]);
    } catch (error) {
      debugPrint('[player] shader cache directory failed: $error');
    }
    var residentAudioMounted = false;
    final options = <String, String>{
      ...audioPipelineOptions,
      'gpu-shader-cache': 'yes',
      'cache': 'yes',
      // Keep the last decoded frame on screen while a new stream is being
      // opened for a quality / part switch.
      'keep-open': 'yes',
      'demuxer-max-bytes': '33554432',
      'demuxer-max-back-bytes': '16777216',
      'demuxer-readahead-secs': '12',
      // Point-on-demand stays non-timeshifted by default; external anime /
      // live profiles must never leak force-seekable into the shared engine.
      'force-seekable': 'no',
      'network-timeout': '10',
      // Headroom so EBU R128 loudness normalization can boost quiet tracks.
      'volume-max': '150',
    };
    for (final entry in options.entries) {
      try {
        await native.command(['set', entry.key, entry.value]);
        if (entry.key == 'af') residentAudioMounted = true;
      } catch (error) {
        debugPrint('[player] mpv option ${entry.key} failed: $error');
      }
    }
    if (residentAudioMounted) {
      _appliedAudioFilter = residentAudioFilter;
    }
    await probeCapabilities(native);
  }

  /// Clears every GLSL pass and the RTX VSR/`vf` chain on [player].
  ///
  /// Used when entering PiP (where shaders have no visual benefit and only burn
  /// GPU), when suspending, and before tearing a piP session down.
  static Future<void> clearShaderChain(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['change-list', 'glsl-shaders', 'clr', '']);
    } catch (error) {
      debugPrint('[player] clear glsl-shaders failed: $error');
    }
    try {
      await native.command(['set', 'vf', '']);
    } catch (error) {
      debugPrint('[player] clear vf failed: $error');
    }
  }

  /// Stops the owned stream, clears shaders and releases the shared libmpv
  /// instance and texture immediately instead of waiting for the idle timer.
  ///
  /// Used when the user closes the mini-PiP window: no zombie decoder buffer
  /// or GL context may stay alive in the background.
  static Future<void> stopAndRelease(Object owner) async {
    if (!identical(_currentOwner, owner)) return;
    _cancelIdleRelease();
    // Single idempotent reset path: suspend() performs mute, stop and shader
    // cleanup exactly once; don't issue the same native commands again here.
    await suspend(owner, clearShaders: true);
    if (identical(_currentOwner, null)) {
      _cancelIdleRelease();
      await release();
    }
  }

  /// Leaves the shared texture alive, clears owner retention, and unloads the
  /// current stream.
  ///
  /// [clearShaders] forces one GLSL/VF cleanup pass even when the cached
  /// [shaderChainActive] flag is already false (used by [stopAndRelease] so a
  /// teardown can never leave a stale shader chain behind).
  static Future<void> suspend(
    Object owner, {
    bool restoreBaseNetwork = false,
    bool clearShaders = false,
  }) async {
    if (!identical(_currentOwner, owner)) return;
    _owner = null;
    _externalMedia = null;
    final epoch = ++_ownershipEpoch;
    final player = _player;
    if (player == null) {
      _hasLoadedStream = false;
      return;
    }
    // Mute first: `stop()` can be queued behind an in-flight open command,
    // and a deferred stop must never leave audible output in between.
    try {
      await player.setVolume(0);
    } catch (error) {
      debugPrint('[player] mute on suspend failed: $error');
    }
    if (_ownershipEpoch != epoch) return;
    try {
      await player.stop();
    } catch (error) {
      debugPrint('[player] stop failed: $error');
    }
    if (_ownershipEpoch == epoch) {
      _hasLoadedStream = false;
      if (shaderChainActive || clearShaders) {
        await clearShaderChain(player);
        shaderChainActive = false;
      }
      // Keep the resident tempo filter mounted across sessions; only strip
      // the session's loudness graph instead of clearing the whole `af` chain.
      if (_appliedAudioFilter != residentAudioFilter) {
        final native = player.platform;
        if (native is NativePlayer) {
          try {
            await native.command(['set', 'af', residentAudioFilter]);
          } catch (error) {
            debugPrint(
              '[player] restore resident af on suspend failed: $error',
            );
          }
        }
        _appliedAudioFilter = residentAudioFilter;
      }
      if (restoreBaseNetwork) {
        await restoreBaseNetworkProfile();
      }
      if (_ownershipEpoch == epoch && _currentOwner == null) {
        _scheduleIdleRelease();
      }
    }
  }

  static void _cancelIdleRelease() {
    _idleReleaseTimer?.cancel();
    _idleReleaseTimer = null;
  }

  static void _scheduleIdleRelease() {
    _cancelIdleRelease();
    if (_player == null && onDisposeForTesting == null) return;
    final delay = _shaderUsedSinceCreate
        ? (shaderIdleReleaseDelayOverrideForTesting ?? shaderIdleReleaseDelay)
        : (defaultIdleReleaseDelayOverrideForTesting ??
              defaultIdleReleaseDelay);
    _idleReleaseTimer = Timer(delay, () {
      _idleReleaseTimer = null;
      unawaited(releaseIfIdle());
    });
  }

  /// Releases the shared libmpv engine and D3D11/ANGLE texture when no page
  /// owns it and no initialization is active. Safe to call before creating a
  /// separate engine (e.g. [LiveSession]) to avoid stacking two libmpv
  /// instances in memory.
  static Future<bool> releaseIfIdle() async {
    _cancelIdleRelease();
    if (_currentOwner != null || _initializing != null) return false;
    final pendingDispose = _disposing;
    if (pendingDispose != null) {
      await pendingDispose;
      return false;
    }
    if (_player == null && _controller == null && onDisposeForTesting == null) {
      return false;
    }
    await release();
    return true;
  }

  /// Stops an active or hung stream for [owner] without releasing ownership.
  static Future<void> stopActiveStream(Object owner) async {
    if (!identical(_currentOwner, owner)) return;
    _externalMedia = null;
    _hasLoadedStream = false;
    try {
      await _player?.stop();
    } catch (error) {
      debugPrint('[player] stop active stream failed: $error');
    }
  }

  static Future<void> pause(Object owner) async {
    if (!identical(_currentOwner, owner)) return;
    try {
      await _player?.pause();
    } catch (error) {
      debugPrint('[player] pause failed: $error');
    }
  }

  /// Releases the shared libmpv instance and texture. Serialized through
  /// [_disposing] so a rapid re-acquire waits for disposal to finish before
  /// creating a new [Player] and texture.
  static Future<void> release() async {
    _cancelIdleRelease();
    final existingDispose = _disposing;
    if (existingDispose != null) {
      await existingDispose;
      return;
    }
    final player = _player;
    _player = null;
    _controller = null;
    _videoOutput = null;
    _configured = false;
    _owner = null;
    _ownershipEpoch++;
    _hasLoadedStream = false;
    _animeNetworkProfileActive = false;
    _shaderChainActive = false;
    _shaderUsedSinceCreate = false;
    _appliedAudioFilter = '';
    // The retained external [Media] only anchors media_kit's header cache
    // entry for the stream currently loaded; release it with the engine.
    if (_externalMedia != null) _externalMedia = null;
    final testHook = onDisposeForTesting;
    if (player == null && testHook == null) return;
    final future = () async {
      if (player != null) {
        await player.dispose();
      }
      if (testHook != null) {
        await testHook();
      }
    }();
    _disposing = future;
    try {
      await future;
    } finally {
      if (identical(_disposing, future)) _disposing = null;
    }
  }
}
