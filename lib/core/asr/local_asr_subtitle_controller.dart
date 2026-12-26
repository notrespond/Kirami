import 'dart:async';
import 'dart:io' show File, Platform, pid;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../player/bili_subtitle_controller.dart';
import 'asr_manifest.dart';
import 'asr_protocol.dart';
import 'local_asr_plugin_manager.dart';
import 'local_asr_sidecar.dart';
import 'local_caption_layout.dart';
import 'lookahead_subtitle_timeline.dart';
import 'subtitle_translator.dart';

enum LocalAsrPhase { inactive, starting, running, error }

/// Source metadata required to run SenseVoice in VOD lookahead mode using the
/// bundled `libmpv-2.dll`.
class AsrLookaheadSource {
  const AsrLookaheadSource({
    required this.mediaUrl,
    this.backupUrl = '',
    this.userAgent = '',
    this.referer = '',
    this.cookie = '',
    this.headers = const [],
    this.positionMs = 0,
    this.isPgc = false,
  });

  final String mediaUrl;
  final String backupUrl;
  final String userAgent;
  final String referer;
  final String cookie;
  final List<String> headers;
  final int positionMs;
  final bool isPgc;

  bool get isEligible => !isPgc && mediaUrl.trim().isNotEmpty;
}

String? _defaultResolveLibmpvPath() {
  try {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidate = p.join(exeDir, 'libmpv-2.dll');
    if (File(candidate).existsSync()) return candidate;
  } catch (_) {}
  return null;
}

/// Session-scoped local streaming caption source + sidecar lifecycle driver.
///
/// Implements [SubtitleOverlaySource] so the existing [BiliSubtitleOverlay]
/// renders both official tracks and local captions with identical styling.
class LocalAsrController extends ChangeNotifier implements SubtitleOverlaySource {
  LocalAsrController({
    required this.manager,
    LocalAsrSidecar? sidecar,
    this.translator,
    double fontSize = 18.0,
    double bgOpacity = 0.65,
    int threads = 2,
    String defaultLanguage = 'auto',
    this._preferGpu = true,
    this._translateEnabled = false,
    this._bilingual = true,
    this.onTranslateEnabledChanged,
    this.onBilingualChanged,
    this._finalClearDelay = defaultFinalClearDelay,
    this._partialRevealDelay = defaultPartialRevealDelay,
    this._partialClearDelay = defaultPartialClearDelay,
    this._partialTranslateInterval = defaultPartialTranslateInterval,
    this._libmpvPathResolver = _defaultResolveLibmpvPath,
  }) : _sidecar = sidecar ?? LocalAsrSidecar(),
       _fontSize = _normalizeFontSize(fontSize),
       _bgOpacity = bgOpacity.clamp(0.0, 0.9).toDouble(),
       _preferredThreads = threads.clamp(1, 4),
       _preferredLanguage = normalizeAsrLanguage(defaultLanguage),
       _activeLanguage = normalizeAsrLanguage(defaultLanguage) {
    _sidecar.onEvent = _onSidecarEvent;
    _sidecar.onFailure = _onSidecarFailure;
    manager.addListener(_onManagerChanged);
    translator?.addListener(_onTranslatorChanged);
  }

  static const String startingHint = '本地实时字幕加载中…';
  static const String mutedHint = '静音状态下无法识别本地实时字幕';
  static const String errorHint = '本地实时字幕不可用，可在字幕菜单重试';
  static const String _modelVersion = 'x-asr-480ms-zh-en-int8-2026-06-05';
  static const Duration defaultFinalClearDelay = Duration(milliseconds: 2200);
  static const Duration defaultPartialRevealDelay = Duration(
    milliseconds: 1200,
  );
  static const Duration defaultPartialClearDelay = Duration(milliseconds: 3000);
  static const Duration defaultPartialTranslateInterval = Duration(
    milliseconds: 650,
  );
  static const Duration _partialTranslateStallGuard = Duration(
    milliseconds: 1800,
  );

  final LocalAsrPluginManager manager;
  final LocalAsrSidecar _sidecar;
  final SubtitleTranslator? translator;
  final ValueChanged<bool>? onTranslateEnabledChanged;
  final ValueChanged<bool>? onBilingualChanged;
  final Duration _finalClearDelay;
  final Duration _partialRevealDelay;
  final Duration _partialClearDelay;
  final Duration _partialTranslateInterval;
  final String? Function() _libmpvPathResolver;

  @override
  final ValueNotifier<ActiveSubtitleFrame> activeFrame = ValueNotifier(
    ActiveSubtitleFrame.empty,
  );

  double _fontSize;
  double _bgOpacity;
  int _preferredThreads;
  String _preferredLanguage;
  String _activeLanguage;
  bool _preferGpu;
  bool _translateEnabled;
  bool _bilingual;
  String _translatedText = '';
  int _translatedEpoch = -1;
  int _translatedSentenceId = -1;
  int _translatedSeq = -1;
  String _translatedSourceText = '';
  String _lastSentTranslateText = '';
  String _inFlightTranslateText = '';
  int _inFlightTranslateEpoch = -1;
  int _inFlightTranslateSentenceId = -1;
  int _inFlightTranslateSeq = -1;
  DateTime? _inFlightTranslateStartedAt;
  DateTime? _lastTranslateRequestAt;
  Timer? _partialTranslateTimer;
  AsrProfileId _activeProfile = AsrProfileId.zipformerZhEnCpu;
  String _detectedLang = '';
  String _mediaTitle = '';
  final List<({String source, String target})> _recentTranslationPairs = [];
  String _detectedBackend = '';
  String _deviceName = '';
  final LookaheadSubtitleTimeline _timeline = LookaheadSubtitleTimeline();
  bool _lookaheadActive = false;
  bool _lookaheadFallbackUsed = false;
  String? _lookaheadFallbackReason;
  AsrLookaheadSource? _lookaheadSource;
  Object? _lookaheadSourceOwner;
  int _playbackPosMs = 0;
  int _lookaheadStartMs = 0;
  double _playbackRate = 1.0;
  bool _buffering = false;
  bool _heavyShaderActive = false;
  DateTime? _lastPlaybackIpcAt;
  bool _lastPlaybackIpcPaused = false;
  int _lastPlaybackIpcPosMs = -1;
  int _lastPlaybackIpcLookaheadMs = -1;
  int _pendingShrinkLookaheadMs = -1;
  DateTime? _pendingShrinkSince;
  int _lastNotifiedAheadSec = -1;
  bool _lastNotifiedEof = false;
  bool _lookaheadTranslateInFlight = false;
  LocalAsrPhase _phase = LocalAsrPhase.inactive;
  Object? _owner;
  int? _targetPid;
  int _activeThreads = 2;
  int _generation = 0;
  int _sidecarGeneration = 0;
  int _epoch = 0;
  int _sentenceId = -1;
  int _lastSeq = -1;
  bool _paused = false;
  bool _silenced = false;
  bool _resetPending = false;
  bool _disposed = false;

  /// Full normalized text of the sentence currently being streamed (including
  /// an in-progress trailing word). Cleared when a frozen caption takes over.
  String _sentenceText = '';
  bool _sentenceFinalized = false;
  bool _partialRevealed = false;
  Timer? _idleClearTimer;
  Timer? _partialRevealTimer;

  /// Caption frozen on pause, or held after resume until the new epoch emits
  /// displayable text (prevents a blank flash when playback resumes).
  String _heldText = '';
  String? _errorCode;
  String? _errorMessage;

  LocalAsrPhase get phase => _phase;
  bool get isSelected => _phase != LocalAsrPhase.inactive;
  bool get isStarting => _phase == LocalAsrPhase.starting;
  bool get isRunning => _phase == LocalAsrPhase.running;
  bool get hasError => _phase == LocalAsrPhase.error;
  String? get errorCode => _errorCode;
  String? get errorMessage => _errorMessage;
  Object? get activeOwner => _owner;
  int? get activeTargetPid => _targetPid;
  int get activeThreads => _activeThreads;
  int get preferredThreads => _preferredThreads;
  AsrProfileId get activeProfile => _activeProfile;
  String get preferredLanguage => _preferredLanguage;
  String get activeLanguage => _activeLanguage;
  String get detectedLang => _detectedLang;
  String get mediaTitle => _mediaTitle;
  bool get preferGpu => _preferGpu;
  bool get translateEnabled => _translateEnabled;
  bool get bilingual => _bilingual;
  String get detectedBackend => _detectedBackend;
  String get deviceName => _deviceName;
  bool get isUsingCpuFallback =>
      _activeProfile.isGpu &&
      _phase == LocalAsrPhase.running &&
      _detectedBackend == 'cpu';
  bool get isLookaheadActive =>
      _lookaheadActive && _phase == LocalAsrPhase.running;
  bool get isLookaheadMode => _lookaheadActive;
  bool get lookaheadEof => _timeline.eof;
  int get lookaheadDecodedMs => _timeline.decodedMs;
  int get lookaheadInferredMs => _timeline.inferredMs;
  int get lookaheadBufferedAheadMs =>
      _lookaheadActive ? _timeline.bufferedAheadMs(_playbackPosMs) : 0;
  String? get lookaheadFallbackReason => _lookaheadFallbackReason;
  bool get paused => _paused;
  bool get silenced => _silenced;
  String get modelVersion => _activeProfile.isGpu
      ? AsrDistribution.sensevoiceModelId
      : _modelVersion;
  @visibleForTesting
  LocalAsrSidecar get sidecar => _sidecar;

  @override
  double get fontSize => _fontSize;

  @override
  double get bgOpacity => _bgOpacity;

  @override
  int? get maxPrimaryLines => 2;

  void setLookaheadSource(Object owner, AsrLookaheadSource? source) {
    if (source == null) {
      if (identical(_lookaheadSourceOwner, owner)) {
        _lookaheadSourceOwner = null;
        _lookaheadSource = null;
      }
      return;
    }
    _lookaheadSourceOwner = owner;
    _lookaheadSource = source;
  }

  AsrLookaheadSource? _resolveLookaheadSourceFor(Object owner) {
    if (!identical(_lookaheadSourceOwner, owner)) return null;
    return _lookaheadSource;
  }

  void _clearLookaheadRuntimeState() {
    _lookaheadActive = false;
    _lookaheadStartMs = 0;
    _lookaheadTranslateInFlight = false;
    _lastPlaybackIpcAt = null;
    _lastPlaybackIpcPaused = false;
    _lastPlaybackIpcPosMs = -1;
    _lastPlaybackIpcLookaheadMs = -1;
    _pendingShrinkLookaheadMs = -1;
    _pendingShrinkSince = null;
    _lastNotifiedAheadSec = -1;
    _lastNotifiedEof = false;
    _timeline.resetForEpoch(_epoch);
  }

  ({int lookaheadMs, int translateAheadMs}) _currentLookaheadTargets() {
    final isCpuProfile = !_activeProfile.isGpu;
    return computeLookaheadTargets(
      rate: _playbackRate,
      paused: _paused,
      buffering: _buffering,
      heavyShaderActive: isCpuProfile ? false : _heavyShaderActive,
      isCpuFallback: isUsingCpuFallback,
      translateEnabled: _translateEnabled,
      isCpuProfile: isCpuProfile,
    );
  }

  int _resolveEffectiveLookaheadMs({required DateTime now}) {
    final target = _currentLookaheadTargets().lookaheadMs;
    if (_lastPlaybackIpcLookaheadMs < 0 ||
        _buffering ||
        target >= _lastPlaybackIpcLookaheadMs) {
      _pendingShrinkLookaheadMs = -1;
      _pendingShrinkSince = null;
      return target;
    }
    if (_pendingShrinkLookaheadMs != target || _pendingShrinkSince == null) {
      _pendingShrinkLookaheadMs = target;
      _pendingShrinkSince = now;
      return _lastPlaybackIpcLookaheadMs;
    }
    if (now.difference(_pendingShrinkSince!) >= const Duration(seconds: 2)) {
      _pendingShrinkLookaheadMs = -1;
      _pendingShrinkSince = null;
      return target;
    }
    return _lastPlaybackIpcLookaheadMs;
  }

  ActiveSubtitleFrame _resolveLookaheadFrame(int posMs) {
    final cue = _timeline.activeCueAt(posMs);
    if (cue == null) return ActiveSubtitleFrame.empty;
    return cue.frameAt(
      posMs,
      showTranslation: _translateEnabled,
      bilingual: _bilingual,
    );
  }

  bool _isLookaheadFallbackError(String code) {
    return code.startsWith('LOOKAHEAD_') ||
        code.startsWith('LIBMPV_') ||
        code == 'PIPE_CREATE_FAILED' ||
        code == 'SIDECAR_NO_LOOKAHEAD';
  }

  void _fallbackToWasapi(String reason) {
    final owner = _owner;
    final targetPid = _targetPid;
    if (owner == null || targetPid == null || _lookaheadFallbackUsed) return;
    debugPrint('[asr] lookahead falling back to WASAPI reason=$reason');
    _lookaheadFallbackUsed = true;
    _lookaheadFallbackReason = reason;
    _lookaheadActive = false;
    unawaited(
      activate(
        owner: owner,
        targetPid: targetPid,
        threads: _activeThreads,
        profile: _activeProfile,
        language: _activeLanguage,
        preferGpu: _preferGpu,
        paused: _paused,
        silenced: _silenced,
        allowLookahead: false,
      ),
    );
  }

  void _pumpLookaheadTranslation() {
    if (_disposed ||
        !_lookaheadActive ||
        !_translateEnabled ||
        _phase != LocalAsrPhase.running ||
        _lookaheadTranslateInFlight) {
      return;
    }
    final svc = translator;
    if (svc == null || !svc.hasCredentials || svc.isCircuitOpen) return;
    final cue = _timeline.nextCueToTranslate(
      positionMs: _playbackPosMs,
      translateAheadMs: _currentLookaheadTargets().translateAheadMs,
      resolveSourceLang: (item) {
        if (_activeProfile.isGpu && _activeLanguage != 'auto') {
          return _activeLanguage;
        }
        return item.lang.isNotEmpty ? item.lang : 'auto';
      },
    );
    if (cue == null) return;
    cue.translationAttempted = true;
    _lookaheadTranslateInFlight = true;
    final epoch = cue.epoch;
    final sourceLang = _activeProfile.isGpu && _activeLanguage != 'auto'
        ? _activeLanguage
        : (cue.lang.isNotEmpty ? cue.lang : 'auto');
    final context = SubtitleTranslationContext(
      mediaTitle: _mediaTitle,
      recentPairs: _timeline.recentPairsBefore(cue.startMs),
    );
    unawaited(
      svc
          .translateFinal(
            text: cue.text,
            sourceLang: sourceLang,
            epoch: epoch,
            seq: cue.seq,
            context: context,
          )
          .then((result) {
            if (epoch != _epoch) return;
            _lookaheadTranslateInFlight = false;
            if (_disposed ||
                !_lookaheadActive ||
                !_translateEnabled ||
                _phase != LocalAsrPhase.running) {
              return;
            }
            if (result != null && result.isNotEmpty) {
              cue.translatedText = result;
              final current = _timeline.activeCueAt(_playbackPosMs);
              if (current?.seq == cue.seq) {
                _updateFrame();
              }
            }
            _pumpLookaheadTranslation();
          })
          .catchError((Object _) {
            if (epoch != _epoch) return;
            _lookaheadTranslateInFlight = false;
          }),
    );
  }

  void syncPlaybackPosition({
    required Object owner,
    required Duration position,
    required bool paused,
    bool explicitSeek = false,
    double? rate,
    bool? buffering,
    bool? heavyShaderActive,
  }) {
    if (_disposed || !identical(owner, _owner)) return;
    final posMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final prevPosMs = _playbackPosMs;
    _playbackPosMs = posMs;
    _paused = paused;
    if (rate != null && rate.isFinite) _playbackRate = rate;
    if (buffering != null) _buffering = buffering;
    if (heavyShaderActive != null) _heavyShaderActive = heavyShaderActive;
    if (!_lookaheadActive || _phase != LocalAsrPhase.running) return;

    final delta = posMs - prevPosMs;
    final isJump =
        explicitSeek ||
        (_lastPlaybackIpcPosMs >= 0 && (delta < -1500 || delta > 3500));
    final now = DateTime.now();
    if (isJump) {
      _sendLookaheadSeek(posMs);
      _lastPlaybackIpcAt = now;
      _lastPlaybackIpcPaused = paused;
      _lastPlaybackIpcPosMs = posMs;
      return;
    }

    _timeline.pruneAround(posMs);
    final effectiveLookaheadMs = _resolveEffectiveLookaheadMs(now: now);
    final shouldSendPlayback =
        _lastPlaybackIpcAt == null ||
        _lastPlaybackIpcPaused != paused ||
        _lastPlaybackIpcLookaheadMs != effectiveLookaheadMs ||
        now.difference(_lastPlaybackIpcAt!) >= const Duration(milliseconds: 500);
    if (shouldSendPlayback) {
      _lastPlaybackIpcAt = now;
      _lastPlaybackIpcPaused = paused;
      _lastPlaybackIpcPosMs = posMs;
      _lastPlaybackIpcLookaheadMs = effectiveLookaheadMs;
      unawaited(
        _sidecar.sendPlayback(
          epoch: _epoch,
          positionMs: posMs,
          paused: paused,
          lookaheadMs: effectiveLookaheadMs,
        ),
      );
    }
    if (_resolveLookaheadFrame(posMs) != activeFrame.value) {
      _updateFrame();
    }
    _pumpLookaheadTranslation();
    _maybeNotifyLookaheadBuffer();
  }

  void _sendLookaheadSeek(int posMs) {
    _epoch++;
    _sentenceId = -1;
    _lastSeq = -1;
    _lookaheadTranslateInFlight = false;
    _timeline.resetForEpoch(_epoch);
    translator?.cancelPending();
    _updateFrame();
    _maybeNotifyLookaheadBuffer(force: true);
    if (_phase == LocalAsrPhase.running) {
      unawaited(_sidecar.sendSeek(epoch: _epoch, positionMs: posMs));
    }
  }

  void _maybeNotifyLookaheadBuffer({bool force = false}) {
    if (!_lookaheadActive) return;
    final aheadSec = (_timeline.bufferedAheadMs(_playbackPosMs) / 1000).floor();
    final eof = _timeline.eof;
    if (force || aheadSec != _lastNotifiedAheadSec || eof != _lastNotifiedEof) {
      _lastNotifiedAheadSec = aheadSec;
      _lastNotifiedEof = eof;
      _notify();
    }
  }

  static double _normalizeFontSize(double size) {
    if (size <= 15.0) return 14.0;
    if (size >= 20.0) return 22.0;
    return 18.0;
  }

  bool isOwnerSelected(Object owner) =>
      isSelected && identical(_owner, owner);

  bool isProfileSelected(Object owner, AsrProfileId profile) =>
      isOwnerSelected(owner) && _activeProfile == profile;

  void updatePreferences({
    double? fontSize,
    double? bgOpacity,
    int? threads,
    String? defaultLanguage,
    bool? preferGpu,
    bool? translateEnabled,
    bool? bilingual,
  }) {
    var changed = false;
    var shouldRestart = false;
    var refreshFrame = false;
    if (fontSize != null) {
      final next = _normalizeFontSize(fontSize);
      if (next != _fontSize) {
        _fontSize = next;
        changed = true;
      }
    }
    if (bgOpacity != null) {
      final next = bgOpacity.clamp(0.0, 0.9).toDouble();
      if ((next - _bgOpacity).abs() > 0.0001) {
        _bgOpacity = next;
        changed = true;
      }
    }
    if (defaultLanguage != null) {
      final nextLang = normalizeAsrLanguage(defaultLanguage);
      if (nextLang != _preferredLanguage) {
        _preferredLanguage = nextLang;
        changed = true;
      }
    }
    if (translateEnabled != null && translateEnabled != _translateEnabled) {
      _translateEnabled = translateEnabled;
      changed = true;
      refreshFrame = true;
      if (translateEnabled) {
        translator?.resetCircuitBreaker();
        if (_lookaheadActive) {
          _timeline.clearTranslations();
          _pumpLookaheadTranslation();
        } else {
          _maybeTranslateCurrentSentence();
        }
      } else {
        translator?.cancelPending();
        _clearTranslatedText();
        if (_lookaheadActive) {
          _timeline.clearTranslations();
          _lookaheadTranslateInFlight = false;
        }
      }
    }
    if (bilingual != null && bilingual != _bilingual) {
      _bilingual = bilingual;
      changed = true;
      refreshFrame = true;
    }
    if (preferGpu != null && preferGpu != _preferGpu) {
      _preferGpu = preferGpu;
      changed = true;
      if (_activeProfile.isGpu &&
          (_phase == LocalAsrPhase.starting ||
              _phase == LocalAsrPhase.running) &&
          _owner != null &&
          _targetPid != null) {
        shouldRestart = true;
      }
    }
    if (threads != null) {
      final nextThreads = threads.clamp(1, 4);
      if (nextThreads != _preferredThreads) {
        _preferredThreads = nextThreads;
        changed = true;
        final usesCpuThreads =
            !_activeProfile.isGpu || !_preferGpu || _detectedBackend == 'cpu';
        if (usesCpuThreads &&
            (_phase == LocalAsrPhase.starting ||
                _phase == LocalAsrPhase.running) &&
            _owner != null &&
            _targetPid != null) {
          shouldRestart = true;
        }
      }
    }
    if (shouldRestart) {
      // Restart explicitly: stop waits for exit before the new process spawns
      // so two sidecars never overlap.
      unawaited(
        activate(
          owner: _owner!,
          targetPid: _targetPid!,
          threads: _preferredThreads,
          profile: _activeProfile,
          language: _activeLanguage,
          preferGpu: _preferGpu,
          paused: _paused,
          silenced: _silenced,
          allowLookahead: !_lookaheadFallbackUsed,
        ),
      );
      return;
    }
    if (refreshFrame) _updateFrame();
    if (changed) _notify();
  }

  void setTranslateEnabled(bool value) {
    if (_translateEnabled == value) return;
    updatePreferences(translateEnabled: value);
    onTranslateEnabledChanged?.call(value);
  }

  void setBilingual(bool value) {
    if (_bilingual == value) return;
    updatePreferences(bilingual: value);
    onBilingualChanged?.call(value);
  }

  void _onTranslatorChanged() {
    if (_disposed) return;
    if (_lookaheadActive && _translateEnabled) {
      _pumpLookaheadTranslation();
    }
    _notify();
  }

  void setMediaTitle(String? title) {
    final cleaned = (title ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final clipped = cleaned.length > 80
        ? cleaned.substring(0, 80).trim()
        : cleaned;
    if (clipped == _mediaTitle) return;
    if (_mediaTitle.isNotEmpty && clipped.isNotEmpty) {
      _recentTranslationPairs.clear();
    }
    _mediaTitle = clipped;
  }

  void _recordTranslationPair(String source, String target) {
    final src = source.trim();
    final dst = target.trim();
    if (src.isEmpty || dst.isEmpty) return;
    if (_recentTranslationPairs.isNotEmpty &&
        _recentTranslationPairs.last.source == src) {
      _recentTranslationPairs[_recentTranslationPairs.length - 1] = (
        source: src,
        target: dst,
      );
      return;
    }
    _recentTranslationPairs.add((source: src, target: dst));
    while (_recentTranslationPairs.length > 2) {
      _recentTranslationPairs.removeAt(0);
    }
  }

  void _cancelPartialTranslateTimer() {
    _partialTranslateTimer?.cancel();
    _partialTranslateTimer = null;
  }

  void _clearTranslatedText() {
    _cancelPartialTranslateTimer();
    _translatedText = '';
    _translatedEpoch = -1;
    _translatedSentenceId = -1;
    _translatedSeq = -1;
    _translatedSourceText = '';
    _lastSentTranslateText = '';
    _inFlightTranslateText = '';
    _inFlightTranslateEpoch = -1;
    _inFlightTranslateSentenceId = -1;
    _inFlightTranslateSeq = -1;
    _inFlightTranslateStartedAt = null;
    _lastTranslateRequestAt = null;
  }

  void _beginNewSentence(int sentenceId) {
    _clearTranslatedText();
    translator?.cancelPending();
    _detectedLang = '';
    _sentenceId = sentenceId;
  }

  String _effectiveTranslateSourceLang() {
    if (_activeProfile.isGpu && _activeLanguage != 'auto') {
      return _activeLanguage;
    }
    if (_detectedLang.isNotEmpty) {
      return _detectedLang;
    }
    return 'auto';
  }

  bool _canTranslateText(String text, {required String sourceLang}) {
    final svc = translator;
    return _translateEnabled &&
        svc != null &&
        svc.hasCredentials &&
        !svc.isCircuitOpen &&
        !shouldSkipSubtitleTranslation(text, sourceLang: sourceLang);
  }

  void _maybeTranslateCurrentSentence() {
    if (_disposed ||
        _phase != LocalAsrPhase.running ||
        _paused ||
        _silenced ||
        _sentenceText.isEmpty) {
      return;
    }
    final sentenceId = _sentenceId < 0 ? 0 : _sentenceId;
    final sourceLang = _effectiveTranslateSourceLang();
    if (!_canTranslateText(_sentenceText, sourceLang: sourceLang)) return;
    if (_sentenceFinalized) {
      unawaited(
        _requestTranslation(
          _sentenceText,
          epoch: _epoch,
          sentenceId: sentenceId,
          seq: _lastSeq,
          isFinal: true,
        ),
      );
    } else {
      _schedulePartialTranslation(
        _sentenceText,
        epoch: _epoch,
        sentenceId: sentenceId,
        seq: _lastSeq,
      );
    }
  }

  void _schedulePartialTranslation(
    String text, {
    required int epoch,
    required int sentenceId,
    required int seq,
  }) {
    final sourceLang = _effectiveTranslateSourceLang();
    if (!_canTranslateText(text, sourceLang: sourceLang)) return;
    if (!shouldTranslatePartialSubtitle(
      text,
      sourceLang: sourceLang,
      previousSentText: _lastSentTranslateText,
    )) {
      return;
    }
    if (_inFlightTranslateEpoch == epoch &&
        _inFlightTranslateSentenceId == sentenceId &&
        _inFlightTranslateText == text) {
      return;
    }
    final now = DateTime.now();
    // Avoid cancelling and starving an in-flight partial request inside the
    // same sentence; completion triggers a trailing check on the newest text.
    final hasActiveInFlight =
        _inFlightTranslateEpoch == epoch &&
        _inFlightTranslateSentenceId == sentenceId &&
        _inFlightTranslateStartedAt != null &&
        now.difference(_inFlightTranslateStartedAt!) <
            _partialTranslateStallGuard;
    if (hasActiveInFlight) {
      return;
    }
    final lastRequestAt = _lastTranslateRequestAt;
    if (lastRequestAt != null) {
      final elapsed = now.difference(lastRequestAt);
      if (elapsed < _partialTranslateInterval) {
        final remaining = _partialTranslateInterval - elapsed;
        _partialTranslateTimer ??= Timer(remaining, () {
          _partialTranslateTimer = null;
          if (_disposed ||
              !_translateEnabled ||
              _phase != LocalAsrPhase.running ||
              _paused ||
              _silenced ||
              _sentenceFinalized ||
              _epoch != epoch ||
              _sentenceId != sentenceId ||
              _sentenceText.isEmpty) {
            return;
          }
          _schedulePartialTranslation(
            _sentenceText,
            epoch: _epoch,
            sentenceId: _sentenceId,
            seq: _lastSeq,
          );
        });
        return;
      }
    }
    _cancelPartialTranslateTimer();
    unawaited(
      _requestTranslation(
        text,
        epoch: epoch,
        sentenceId: sentenceId,
        seq: seq,
        isFinal: false,
      ),
    );
  }

  Future<void> _requestTranslation(
    String text, {
    required int epoch,
    required int sentenceId,
    required int seq,
    required bool isFinal,
  }) async {
    final svc = translator;
    if (svc == null || !_translateEnabled || _disposed) return;
    final sourceLang = _effectiveTranslateSourceLang();
    final startedAt = DateTime.now();
    _lastTranslateRequestAt = startedAt;
    _lastSentTranslateText = text;
    _inFlightTranslateText = text;
    _inFlightTranslateEpoch = epoch;
    _inFlightTranslateSentenceId = sentenceId;
    _inFlightTranslateSeq = seq;
    _inFlightTranslateStartedAt = startedAt;
    String? result;
    final previousPartialTarget =
        !isFinal &&
            _translatedEpoch == epoch &&
            _translatedSentenceId == sentenceId
        ? _translatedText
        : '';
    final translationContext = SubtitleTranslationContext(
      mediaTitle: _mediaTitle,
      recentPairs: List.unmodifiable(_recentTranslationPairs),
      previousPartialTarget: previousPartialTarget,
    );
    try {
      result = await svc.translateFinal(
        text: text,
        sourceLang: sourceLang,
        epoch: epoch,
        seq: seq,
        context: translationContext,
      );
    } finally {
      if (_inFlightTranslateEpoch == epoch &&
          _inFlightTranslateSentenceId == sentenceId &&
          _inFlightTranslateSeq == seq) {
        _inFlightTranslateText = '';
        _inFlightTranslateEpoch = -1;
        _inFlightTranslateSentenceId = -1;
        _inFlightTranslateSeq = -1;
        _inFlightTranslateStartedAt = null;
      }
    }
    if (_disposed ||
        !_translateEnabled ||
        _phase != LocalAsrPhase.running ||
        _paused ||
        _silenced ||
        epoch != _epoch ||
        sentenceId != _sentenceId) {
      return;
    }
    if (result != null && result.isNotEmpty && seq >= _translatedSeq) {
      // Do not overwrite an already translated finalized sentence with an
      // earlier partial response.
      final protectFinal =
          _sentenceFinalized &&
          !isFinal &&
          _translatedSourceText == _sentenceText &&
          _translatedText.isNotEmpty;
      if (!protectFinal) {
        _translatedText = result;
        _translatedEpoch = epoch;
        _translatedSentenceId = sentenceId;
        _translatedSeq = seq;
        _translatedSourceText = text;
        if (_sentenceFinalized) {
          _recordTranslationPair(text, result);
          _scheduleIdleClear(
            _finalClearDelay + const Duration(milliseconds: 400),
          );
        }
        _updateFrame();
      }
    }
    // If newer partial speech arrived while this request was in flight,
    // immediately continue translating (subject to the throttle window).
    if (!_sentenceFinalized &&
        _sentenceText.isNotEmpty &&
        _sentenceText != _lastSentTranslateText) {
      _schedulePartialTranslation(
        _sentenceText,
        epoch: _epoch,
        sentenceId: _sentenceId,
        seq: _lastSeq,
      );
    }
  }

  Future<void> setSessionLanguage(String language) async {
    final next = normalizeAsrLanguage(language);
    if (_activeLanguage == next && _preferredLanguage == next) return;
    _activeLanguage = next;
    _detectedLang = '';
    _clearTranslatedText();
    translator?.cancelPending();
    if (_lookaheadActive) {
      _timeline.clearTranslations();
      _lookaheadTranslateInFlight = false;
    }
    _updateFrame();
    _notify();
    if (_activeProfile.isGpu &&
        (_phase == LocalAsrPhase.starting || _phase == LocalAsrPhase.running) &&
        _owner != null &&
        _targetPid != null) {
      // Prefer in-place hot switch via `set_language` so SenseVoice keeps its
      // loaded weights and Vulkan compute arena without a 1-2s process restart.
      final sent = await _sidecar.setLanguage(next, epoch: _epoch);
      if (sent) {
        if (_lookaheadActive && _phase == LocalAsrPhase.running) {
          _sendLookaheadSeek(_playbackPosMs);
          return;
        }
        if (_phase == LocalAsrPhase.running &&
            !_paused &&
            !_silenced &&
            _sentenceText.isNotEmpty) {
          _maybeTranslateCurrentSentence();
        }
        return;
      }
      await activate(
        owner: _owner!,
        targetPid: _targetPid!,
        threads: _activeThreads,
        profile: _activeProfile,
        language: next,
        preferGpu: _preferGpu,
        paused: _paused,
        silenced: _silenced,
      );
    }
  }

  void _onManagerChanged() {
    if (_disposed) return;
    if (!manager.isInstalled(_activeProfile) &&
        (_phase == LocalAsrPhase.starting ||
            _phase == LocalAsrPhase.running ||
            _phase == LocalAsrPhase.error)) {
      unawaited(disable());
    }
  }

  Future<void> activate({
    required Object owner,
    int? targetPid,
    int? threads,
    AsrProfileId profile = AsrProfileId.zipformerZhEnCpu,
    String? language,
    bool? preferGpu,
    bool paused = false,
    bool silenced = false,
    AsrLookaheadSource? lookaheadSource,
    bool allowLookahead = true,
  }) async {
    if (!manager.isInstalled(profile)) {
      await manager.ensureReady();
      if (_disposed || !manager.isInstalled(profile)) return;
    }
    final exe = manager.runtimeExePathFor(profile);
    final modelDir = manager.modelDirFor(profile);
    if (exe == null || modelDir == null) return;
    final controllerGeneration = ++_generation;
    final effectivePreferGpu = preferGpu ?? _preferGpu;
    final effectiveLanguage = normalizeAsrLanguage(
      language ?? _preferredLanguage,
    );
    final resolvedSource =
        lookaheadSource ?? _resolveLookaheadSourceFor(owner);
    if (lookaheadSource != null) {
      _lookaheadSourceOwner = owner;
      _lookaheadSource = lookaheadSource;
    }
    if (allowLookahead) {
      _lookaheadFallbackUsed = false;
      _lookaheadFallbackReason = null;
    }
    final libmpvPath =
        allowLookahead &&
            resolvedSource != null &&
            resolvedSource.isEligible
        ? _libmpvPathResolver()
        : null;
    final useLookahead =
        libmpvPath != null && libmpvPath.isNotEmpty && resolvedSource != null;
    _owner = owner;
    _targetPid = targetPid ?? pid;
    _activeProfile = profile;
    _activeLanguage = effectiveLanguage;
    _detectedBackend = '';
    _deviceName = '';
    _detectedLang = '';
    _recentTranslationPairs.clear();
    _activeThreads = (threads ?? _preferredThreads).clamp(1, 4);
    _phase = LocalAsrPhase.starting;
    _errorCode = null;
    _errorMessage = null;
    _paused = paused;
    _silenced = silenced;
    _resetPending = false;
    _sentenceText = '';
    _sentenceFinalized = false;
    _partialRevealed = false;
    _clearTranslatedText();
    translator?.cancelPending();
    _cancelCaptionTimers();
    _heldText = '';
    _epoch++;
    _sentenceId = -1;
    _lastSeq = -1;
    _sidecarGeneration = 0;
    _clearLookaheadRuntimeState();
    _lookaheadActive = useLookahead;
    _playbackPosMs = useLookahead
        ? (resolvedSource.positionMs < 0 ? 0 : resolvedSource.positionMs)
        : 0;
    _lookaheadStartMs = _playbackPosMs;
    _updateFrame();
    _notify();

    // Hot-switch invariant: always wait for the previous sidecar (including
    // any VRAM/RAM owned by it) to exit before spawning the new engine.
    await _sidecar.stop();
    if (_disposed || controllerGeneration != _generation) return;

    final startFuture = _sidecar.start(
      executablePath: exe,
      modelDir: modelDir,
      targetPid: _targetPid!,
      threads: _activeThreads,
      epoch: _epoch,
      rule1: kAsrEndpointRule1,
      rule2: kAsrEndpointRule2,
      rule3: kAsrEndpointRule3,
      language: profile.isGpu ? effectiveLanguage : null,
      preferGpu: profile.isGpu ? effectivePreferGpu : null,
      // SenseVoice emits natural clause commas/question/exclamation marks; the
      // sidecar strips ellipses and fake trailing periods even when false.
      stripPunctuation: profile.isGpu ? false : null,
      windowIntervalMs: profile.isGpu ? 500 : null,
      mode: useLookahead ? 'lookahead' : null,
      mediaUrl: useLookahead ? resolvedSource.mediaUrl : null,
      backupUrl: useLookahead && resolvedSource.backupUrl.isNotEmpty
          ? resolvedSource.backupUrl
          : null,
      libmpvPath: useLookahead ? libmpvPath : null,
      userAgent: useLookahead && resolvedSource.userAgent.isNotEmpty
          ? resolvedSource.userAgent
          : null,
      referer: useLookahead && resolvedSource.referer.isNotEmpty
          ? resolvedSource.referer
          : null,
      cookie: useLookahead && resolvedSource.cookie.isNotEmpty
          ? resolvedSource.cookie
          : null,
      headers: useLookahead && resolvedSource.headers.isNotEmpty
          ? resolvedSource.headers
          : null,
      startMs: useLookahead ? _playbackPosMs : null,
      lookaheadMs: useLookahead
          ? _currentLookaheadTargets().lookaheadMs
          : null,
    );
    _sidecarGeneration = _sidecar.generation;
    try {
      await startFuture;
    } catch (error) {
      debugPrint('[asr] sidecar start unexpected error: $error');
      if (!_disposed && controllerGeneration == _generation) {
        _enterError('SIDECAR_START_FAILED', '无法启动离线字幕进程：$error');
      }
    }
  }

  Future<void> retry() async {
    if (_phase != LocalAsrPhase.error) return;
    final owner = _owner;
    final targetPid = _targetPid;
    if (owner == null || targetPid == null) return;
    await activate(
      owner: owner,
      targetPid: targetPid,
      threads: _activeThreads,
      profile: _activeProfile,
      language: _activeLanguage,
      preferGpu: _preferGpu,
      paused: _paused,
      silenced: _silenced,
    );
  }

  void _onSidecarEvent(int generation, AsrEvent event) {
    if (_disposed ||
        generation != _sidecarGeneration ||
        _phase == LocalAsrPhase.inactive) {
      return;
    }
    if (event is AsrReadyEvent) {
      if (_phase != LocalAsrPhase.starting) return;
      if (_lookaheadActive && !event.supportsLookahead) {
        _fallbackToWasapi('SIDECAR_NO_LOOKAHEAD');
        return;
      }
      _phase = LocalAsrPhase.running;
      _detectedBackend = event.backend.trim().toLowerCase().isNotEmpty
          ? event.backend.trim().toLowerCase()
          : (_activeProfile.isGpu ? (_preferGpu ? 'vulkan' : 'cpu') : 'cpu');
      _deviceName = event.deviceName.trim();
      _errorCode = null;
      _errorMessage = null;
      if (_lookaheadActive) {
        final now = DateTime.now();
        final initialLookaheadMs = _resolveEffectiveLookaheadMs(now: now);
        final driftedMs = (_playbackPosMs - _lookaheadStartMs).abs();
        if (driftedMs > 2500) {
          _lookaheadStartMs = _playbackPosMs;
          _sendLookaheadSeek(_playbackPosMs);
        }
        _lastPlaybackIpcAt = now;
        _lastPlaybackIpcPaused = _paused;
        _lastPlaybackIpcPosMs = _playbackPosMs;
        _lastPlaybackIpcLookaheadMs = initialLookaheadMs;
        unawaited(
          _sidecar.sendPlayback(
            epoch: _epoch,
            positionMs: _playbackPosMs,
            paused: _paused,
            lookaheadMs: initialLookaheadMs,
          ),
        );
      } else if (_paused || _silenced || _resetPending) {
        _sendResetEpoch();
      }
      _updateFrame();
      _notify();
      return;
    }
    if (event is AsrCueEvent) {
      if (_phase != LocalAsrPhase.running ||
          !_lookaheadActive ||
          event.epoch != _epoch) {
        return;
      }
      final added = _timeline.addCue(event);
      if (added == null) return;
      if (added.lang.isNotEmpty) {
        _detectedLang = added.lang;
      }
      _timeline.pruneAround(_playbackPosMs);
      final active = _timeline.activeCueAt(_playbackPosMs);
      if (active?.seq == added.seq) {
        _updateFrame();
      }
      _pumpLookaheadTranslation();
      _maybeNotifyLookaheadBuffer();
      return;
    }
    if (event is AsrHorizonEvent) {
      if (_phase != LocalAsrPhase.running ||
          !_lookaheadActive ||
          event.epoch != _epoch) {
        return;
      }
      if (_timeline.updateHorizon(event)) {
        _maybeNotifyLookaheadBuffer();
      }
      return;
    }
    if (event is AsrBackendEvent) {
      if (_phase != LocalAsrPhase.running || event.epoch < _epoch) return;
      final nextBackend = event.backend.trim().toLowerCase();
      if (nextBackend.isNotEmpty) {
        _detectedBackend = nextBackend;
      }
      if (event.deviceName.trim().isNotEmpty) {
        _deviceName = event.deviceName.trim();
      }
      _notify();
      return;
    }
    if (event is AsrPartialEvent) {
      if (_phase != LocalAsrPhase.running ||
          event.epoch != _epoch ||
          _paused ||
          _silenced) {
        return;
      }
      if (event.seq <= _lastSeq) return;
      _lastSeq = event.seq;
      final normalized = normalizeLocalCaptionText(event.text);
      if (normalized.isEmpty) return;
      final isNewSentence =
          _sentenceFinalized ||
          (_sentenceId != -1 && event.sentenceId != _sentenceId);
      if (_sentenceId == -1) {
        _sentenceId = event.sentenceId;
      } else if (isNewSentence) {
        _beginNewSentence(event.sentenceId);
      }
      if (event.lang.isNotEmpty) {
        _detectedLang = event.lang;
      }
      _sentenceText = normalized;
      _sentenceFinalized = false;
      _partialRevealed = false;
      _cancelCaptionTimers();
      // Keep a frozen caption from the previous epoch visible until the new
      // stream has displayable text. SenseVoice outputs full words rather than
      // BPE fragments, so only apply trailing-word withholding on Zipformer.
      final stabilized = _activeProfile.isGpu
          ? normalized
          : stabilizeLocalCaptionPartial(normalized);
      if (stabilized.isNotEmpty) {
        _heldText = '';
      }
      if (stabilized != normalized) {
        _schedulePartialReveal();
      }
      _scheduleIdleClear(_partialClearDelay);
      _updateFrame();
      _schedulePartialTranslation(
        normalized,
        epoch: event.epoch,
        sentenceId: event.sentenceId,
        seq: event.seq,
      );
      return;
    }
    if (event is AsrFinalEvent) {
      if (_phase != LocalAsrPhase.running ||
          event.epoch != _epoch ||
          _paused ||
          _silenced) {
        return;
      }
      if (event.seq <= _lastSeq) return;
      _lastSeq = event.seq;
      final normalized = normalizeLocalCaptionText(event.text);
      if (normalized.isEmpty) return;
      final isNewSentence =
          _sentenceFinalized ||
          (_sentenceId != -1 && event.sentenceId != _sentenceId);
      if (_sentenceId == -1) {
        _sentenceId = event.sentenceId;
      } else if (isNewSentence) {
        _beginNewSentence(event.sentenceId);
      } else {
        _cancelPartialTranslateTimer();
      }
      if (event.lang.isNotEmpty) {
        _detectedLang = event.lang;
      }
      _heldText = '';
      _sentenceText = normalized;
      _sentenceFinalized = true;
      _partialRevealed = false;
      _cancelCaptionTimers();
      final sourceLang = _effectiveTranslateSourceLang();
      final canTranslate = _canTranslateText(normalized, sourceLang: sourceLang);
      final alreadyTranslatedExact =
          canTranslate &&
          _translatedEpoch == event.epoch &&
          _translatedSentenceId == event.sentenceId &&
          _translatedSourceText == normalized &&
          _translatedText.isNotEmpty;
      final alreadyInFlightExact =
          canTranslate &&
          _inFlightTranslateEpoch == event.epoch &&
          _inFlightTranslateSentenceId == event.sentenceId &&
          _inFlightTranslateText == normalized;
      if (alreadyTranslatedExact) {
        _translatedSeq = event.seq;
        _recordTranslationPair(normalized, _translatedText);
        _scheduleIdleClear(
          _finalClearDelay + const Duration(milliseconds: 400),
        );
        _updateFrame();
        return;
      }
      if (alreadyInFlightExact) {
        _scheduleIdleClear(
          _finalClearDelay + const Duration(milliseconds: 2500),
        );
        _updateFrame();
        return;
      }
      _scheduleIdleClear(
        canTranslate
            ? _finalClearDelay + const Duration(milliseconds: 2500)
            : _finalClearDelay,
      );
      _updateFrame();
      if (canTranslate) {
        unawaited(
          _requestTranslation(
            normalized,
            epoch: event.epoch,
            sentenceId: event.sentenceId,
            seq: event.seq,
            isFinal: true,
          ),
        );
      }
      return;
    }
    if (event is AsrErrorEvent) {
      if (event.fatal) {
        if (_lookaheadActive &&
            !_lookaheadFallbackUsed &&
            _isLookaheadFallbackError(event.code)) {
          _fallbackToWasapi(event.code);
          return;
        }
        _enterError(event.code, event.message);
      } else {
        debugPrint(
          '[asr] sidecar nonfatal error ${event.code}: ${event.message}',
        );
      }
    }
  }

  void _onSidecarFailure(int generation, String code, String message) {
    if (_disposed ||
        generation != _sidecarGeneration ||
        _phase == LocalAsrPhase.inactive) {
      return;
    }
    if (_phase == LocalAsrPhase.starting ||
        _phase == LocalAsrPhase.running ||
        _phase == LocalAsrPhase.error) {
      if (_lookaheadActive &&
          !_lookaheadFallbackUsed &&
          _isLookaheadFallbackError(code)) {
        _fallbackToWasapi(code);
        return;
      }
      _enterError(code, message);
    }
  }

  void _enterError(String code, String message) {
    debugPrint('[asr] sidecar error code=$code message=$message');
    _generation++;
    _sidecarGeneration = 0;
    _phase = LocalAsrPhase.error;
    _detectedBackend = '';
    _deviceName = '';
    _errorCode = code;
    _errorMessage = _humanizeError(code, message);
    _sentenceText = '';
    _sentenceFinalized = false;
    _partialRevealed = false;
    _clearTranslatedText();
    translator?.cancelPending();
    _cancelCaptionTimers();
    _heldText = '';
    _resetPending = false;
    _lookaheadActive = false;
    _lookaheadTranslateInFlight = false;
    _updateFrame();
    _notify();
    unawaited(_sidecar.stop());
  }

  static String _humanizeError(String code, String message) {
    return switch (code) {
      'AUDIO_CAPTURE_LOST' => '音频设备已切换或不可用，本地实时字幕已停止，可点击重试',
      'UNSUPPORTED_OS' =>
        '当前 Windows 版本不支持进程音频环回（需 Windows 10 Build 20348 及以上）',
      'MODEL_FILES_MISSING' || 'MODEL_LOAD_FAILED' =>
        '离线字幕模型加载失败，请检查插件完整性或重新安装',
      'AUDIO_ACTIVATION_FAILED' ||
      'AUDIO_INIT_FAILED' ||
      'AUDIO_DEVICE_UNAVAILABLE' => '音频设备初始化失败，请检查系统输出设备',
      'TARGET_PROCESS_NOT_FOUND' => '未找到播放进程，无法采集音频',
      'SIDECAR_EXITED' => '离线字幕进程意外退出，可点击重试',
      _ => '本地实时字幕暂不可用，请稍后重试',
    };
  }

  void syncSession({
    required Object owner,
    required bool playing,
    required bool muted,
    required double volume,
    required bool pipActive,
    double? rate,
    bool? buffering,
    bool? heavyShaderActive,
  }) {
    if (_disposed || !identical(owner, _owner)) return;
    if (pipActive) {
      unawaited(disable(owner: owner));
      return;
    }
    final paused = !playing;
    final silenced = muted || volume <= 0;
    if (rate != null && rate.isFinite) _playbackRate = rate;
    if (buffering != null) _buffering = buffering;
    if (heavyShaderActive != null) _heavyShaderActive = heavyShaderActive;
    if (_lookaheadActive) {
      _silenced = silenced;
      final pausedChanged = paused != _paused;
      _paused = paused;
      if (_phase == LocalAsrPhase.running) {
        final now = DateTime.now();
        final effectiveLookaheadMs = _resolveEffectiveLookaheadMs(now: now);
        if (pausedChanged ||
            _lastPlaybackIpcLookaheadMs != effectiveLookaheadMs) {
          _lastPlaybackIpcAt = now;
          _lastPlaybackIpcPaused = paused;
          _lastPlaybackIpcPosMs = _playbackPosMs;
          _lastPlaybackIpcLookaheadMs = effectiveLookaheadMs;
          unawaited(
            _sidecar.sendPlayback(
              epoch: _epoch,
              positionMs: _playbackPosMs,
              paused: paused,
              lookaheadMs: effectiveLookaheadMs,
            ),
          );
        }
      }
      if (pausedChanged) _notify();
      return;
    }
    if (_phase == LocalAsrPhase.error) {
      _paused = paused;
      _silenced = silenced;
      return;
    }
    if (_phase != LocalAsrPhase.starting &&
        _phase != LocalAsrPhase.running) {
      return;
    }
    if (paused == _paused && silenced == _silenced) return;
    final wasPaused = _paused;
    final wasSilenced = _silenced;
    _paused = paused;
    _silenced = silenced;

    // Muting/unmuting is an explicit clear boundary (the muted hint must
    // immediately replace any frozen/streamed caption).
    if (silenced != wasSilenced) {
      _clearCaptionsAndReset();
      _updateFrame();
      _notify();
      return;
    }

    if (paused && !wasPaused) {
      // Freeze the currently displayed sentence in full (including an
      // in-progress trailing word) and discard sidecar tail noise.
      _heldText = _sentenceText.isNotEmpty ? _sentenceText : _heldText;
      _sentenceText = '';
      _sentenceFinalized = false;
      _partialRevealed = false;
      _clearTranslatedText();
      translator?.cancelPending();
      _cancelCaptionTimers();
      _sendResetEpoch();
      _updateFrame();
      _notify();
      return;
    }

    if (!paused && wasPaused) {
      // Resume: restart the sidecar stream on a fresh epoch while keeping the
      // frozen caption visible until the new stream emits displayable text.
      if (_heldText.isEmpty && _sentenceText.isNotEmpty) {
        _heldText = _sentenceText;
      }
      _sentenceText = '';
      _sentenceFinalized = false;
      _partialRevealed = false;
      _cancelCaptionTimers();
      if (_heldText.isNotEmpty) {
        _scheduleIdleClear(_finalClearDelay);
      }
      _sendResetEpoch();
      _updateFrame();
      _notify();
      return;
    }

    _clearCaptionsAndReset();
    _updateFrame();
    _notify();
  }

  void resetForMediaChange({Object? owner, String reason = ''}) {
    if (_disposed) return;
    if (owner != null && !identical(owner, _owner)) return;
    if (_phase != LocalAsrPhase.starting &&
        _phase != LocalAsrPhase.running) {
      return;
    }
    if (reason.isNotEmpty) {
      debugPrint('[asr] reset captions for $reason');
    }
    if (_lookaheadActive) {
      if (reason == 'seek') return;
      final currentOwner = _owner;
      final currentTargetPid = _targetPid;
      if (currentOwner != null && currentTargetPid != null) {
        final refreshed = _resolveLookaheadSourceFor(currentOwner);
        if (reason == 'page' || reason == 'load') {
          unawaited(
            activate(
              owner: currentOwner,
              targetPid: currentTargetPid,
              threads: _activeThreads,
              profile: _activeProfile,
              language: _activeLanguage,
              preferGpu: _preferGpu,
              paused: _paused,
              silenced: _silenced,
              lookaheadSource: refreshed,
            ),
          );
          return;
        }
      }
      return;
    }
    _clearCaptionsAndReset();
    _updateFrame();
    _notify();
  }

  void onPipEntered({Object? owner}) {
    unawaited(disable(owner: owner));
  }

  void _cancelCaptionTimers() {
    _idleClearTimer?.cancel();
    _idleClearTimer = null;
    _partialRevealTimer?.cancel();
    _partialRevealTimer = null;
  }

  void _scheduleIdleClear(Duration delay) {
    _idleClearTimer?.cancel();
    _idleClearTimer = Timer(delay, () {
      _idleClearTimer = null;
      if (_disposed ||
          _paused ||
          _silenced ||
          _phase != LocalAsrPhase.running) {
        return;
      }
      _partialRevealTimer?.cancel();
      _partialRevealTimer = null;
      _partialRevealed = false;
      if (_sentenceText.isEmpty && _heldText.isEmpty && !_sentenceFinalized) {
        return;
      }
      _sentenceText = '';
      _sentenceFinalized = false;
      _heldText = '';
      _clearTranslatedText();
      _updateFrame();
    });
  }

  void _schedulePartialReveal() {
    _partialRevealTimer?.cancel();
    _partialRevealTimer = Timer(_partialRevealDelay, () {
      _partialRevealTimer = null;
      if (_disposed ||
          _paused ||
          _silenced ||
          _phase != LocalAsrPhase.running ||
          _sentenceText.isEmpty ||
          _sentenceFinalized) {
        return;
      }
      _partialRevealed = true;
      _heldText = '';
      _updateFrame();
    });
  }

  void _clearCaptionsAndReset() {
    _cancelCaptionTimers();
    _partialRevealed = false;
    _sentenceText = '';
    _sentenceFinalized = false;
    _heldText = '';
    _clearTranslatedText();
    _detectedLang = '';
    _recentTranslationPairs.clear();
    translator?.cancelPending();
    _sendResetEpoch();
  }

  void _sendResetEpoch() {
    _epoch++;
    _sentenceId = -1;
    _lastSeq = -1;
    if (_phase == LocalAsrPhase.running) {
      _resetPending = false;
      unawaited(_sidecar.reset(_epoch));
    } else {
      _resetPending = true;
    }
  }

  Future<void> disable({Object? owner}) async {
    if (owner != null && !identical(owner, _owner)) return;
    final hadProcess =
        _phase == LocalAsrPhase.starting ||
        _phase == LocalAsrPhase.running ||
        _phase == LocalAsrPhase.error ||
        _sidecar.isActive ||
        _sidecar.state == LocalAsrSidecarState.stopping;
    final changed =
        _phase != LocalAsrPhase.inactive ||
        _owner != null ||
        _errorCode != null ||
        _errorMessage != null ||
        !activeFrame.value.isEmpty;
    _generation++;
    _sidecarGeneration = 0;
    _phase = LocalAsrPhase.inactive;
    _owner = null;
    _targetPid = null;
    _detectedBackend = '';
    _deviceName = '';
    _detectedLang = '';
    _recentTranslationPairs.clear();
    _errorCode = null;
    _errorMessage = null;
    _paused = false;
    _silenced = false;
    _resetPending = false;
    _sentenceText = '';
    _sentenceFinalized = false;
    _partialRevealed = false;
    _clearTranslatedText();
    translator?.cancelPending();
    _cancelCaptionTimers();
    _heldText = '';
    _sentenceId = -1;
    _lastSeq = -1;
    _clearLookaheadRuntimeState();
    _playbackRate = 1.0;
    _buffering = false;
    _heavyShaderActive = false;
    _lookaheadFallbackUsed = false;
    _lookaheadFallbackReason = null;
    if (!activeFrame.value.isEmpty) {
      activeFrame.value = ActiveSubtitleFrame.empty;
    }
    if (changed) _notify();
    if (hadProcess) {
      await _sidecar.stop();
    }
  }

  Future<void> stopForUninstall({AsrProfileId? profile}) {
    if (profile != null && profile != _activeProfile) {
      return Future<void>.value();
    }
    return disable();
  }

  void _updateFrame() {
    if (_disposed) return;
    ActiveSubtitleFrame next;
    switch (_phase) {
      case LocalAsrPhase.inactive:
        next = ActiveSubtitleFrame.empty;
      case LocalAsrPhase.starting:
        next = const ActiveSubtitleFrame(hint: startingHint);
      case LocalAsrPhase.error:
        next = const ActiveSubtitleFrame(hint: errorHint);
      case LocalAsrPhase.running:
        if (_lookaheadActive) {
          next = _resolveLookaheadFrame(_playbackPosMs);
        } else if (_silenced) {
          next = const ActiveSubtitleFrame(hint: mutedHint);
        } else {
          final original = _displayPrimaryText();
          if (original.isEmpty) {
            next = ActiveSubtitleFrame.empty;
          } else if (_translateEnabled &&
              _translatedText.isNotEmpty &&
              _translatedEpoch == _epoch &&
              _translatedSentenceId == _sentenceId) {
            next = _bilingual
                ? ActiveSubtitleFrame(
                    primary: original,
                    secondary: _translatedText,
                  )
                : ActiveSubtitleFrame(primary: _translatedText);
          } else {
            next = ActiveSubtitleFrame(primary: original);
          }
        }
    }
    if (activeFrame.value != next) activeFrame.value = next;
  }

  /// Text to display for the running phase. A held/frozen caption always wins
  /// over a new in-progress stream (resume hold), while final sentences show
  /// their complete text and partials hide only the unstable trailing word.
  String _displayPrimaryText() {
    if (_heldText.isNotEmpty) return _heldText;
    if (_sentenceText.isEmpty) return '';
    if (_sentenceFinalized || _partialRevealed || _activeProfile.isGpu) {
      return _sentenceText;
    }
    return stabilizeLocalCaptionPartial(_sentenceText);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelCaptionTimers();
    _cancelPartialTranslateTimer();
    _generation++;
    _sidecarGeneration = 0;
    manager.removeListener(_onManagerChanged);
    translator?.removeListener(_onTranslatorChanged);
    translator?.cancelPending();
    _sidecar.onEvent = null;
    _sidecar.onFailure = null;
    _sidecar.dispose();
    activeFrame.dispose();
    super.dispose();
  }
}
