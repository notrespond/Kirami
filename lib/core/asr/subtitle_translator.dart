import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'builtin_subtitle_glossary.dart';

/// Selectable model preset metadata for providers with fixed official lineups.
class TranslatorModelOption {
  const TranslatorModelOption({required this.id, required this.label});

  final String id;
  final String label;
}

/// Built-in OpenAI-compatible translation API presets.
enum TranslatorProviderPreset {
  deepseek(
    id: 'deepseek',
    label: 'DeepSeek',
    defaultBaseUrl: 'https://api.deepseek.com',
    defaultModel: 'deepseek-flash',
    requiresApiKey: true,
    modelOptions: [
      TranslatorModelOption(
        id: 'deepseek-flash',
        label: 'V4.1 Flash（deepseek-flash）',
      ),
      TranslatorModelOption(
        id: 'deepseek-v4-pro',
        label: 'V4 Pro（deepseek-v4-pro）',
      ),
    ],
  ),
  dashscope(
    id: 'dashscope',
    label: '通义千问',
    defaultBaseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    defaultModel: 'qwen-turbo',
    requiresApiKey: true,
  ),
  siliconflow(
    id: 'siliconflow',
    label: '硅基流动',
    defaultBaseUrl: 'https://api.siliconflow.cn/v1',
    defaultModel: 'Qwen/Qwen2.5-7B-Instruct',
    requiresApiKey: true,
  ),
  openai(
    id: 'openai',
    label: 'OpenAI 兼容',
    defaultBaseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
    requiresApiKey: true,
  ),
  ollama(
    id: 'ollama',
    label: '本地 Ollama',
    defaultBaseUrl: 'http://127.0.0.1:11434/v1',
    defaultModel: 'qwen2.5:3b',
    requiresApiKey: false,
  ),
  custom(
    id: 'custom',
    label: '自定义',
    defaultBaseUrl: '',
    defaultModel: '',
    requiresApiKey: true,
  );

  const TranslatorProviderPreset({
    required this.id,
    required this.label,
    required this.defaultBaseUrl,
    required this.defaultModel,
    required this.requiresApiKey,
    this.modelOptions = const [],
  });

  final String id;
  final String label;
  final String defaultBaseUrl;
  final String defaultModel;
  final bool requiresApiKey;
  final List<TranslatorModelOption> modelOptions;

  static TranslatorProviderPreset fromId(Object? raw) {
    final value = raw is String ? raw.trim().toLowerCase() : '';
    for (final preset in values) {
      if (preset.id == value) return preset;
    }
    return TranslatorProviderPreset.deepseek;
  }
}

enum TranslatorStatusKind {
  idle,
  missingKey,
  translating,
  authError,
  quotaError,
  rateLimited,
  networkError,
  invalidEndpoint,
}

class TranslatorEndpointException implements Exception {
  const TranslatorEndpointException(this.message);
  final String message;

  @override
  String toString() => message;
}

class TranslatorTestResult {
  const TranslatorTestResult({
    required this.ok,
    required this.message,
    this.latencyMs,
  });

  final bool ok;
  final String message;
  final int? latencyMs;
}

bool isLoopbackHost(String host) {
  final normalized = host.trim().toLowerCase();
  return normalized == 'localhost' ||
      normalized == '127.0.0.1' ||
      normalized == '::1' ||
      normalized == '[::1]';
}

/// Validates and normalizes an OpenAI-compatible base URL to `/chat/completions`.
///
/// Enforces HTTPS for all non-loopback endpoints so API keys and subtitles are
/// never sent over plaintext HTTP across the network.
Uri resolveChatCompletionsUri(String rawBaseUrl) {
  final trimmed = rawBaseUrl.trim();
  if (trimmed.isEmpty) {
    throw const TranslatorEndpointException('请先填写接口地址');
  }
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
    throw const TranslatorEndpointException('接口地址格式无效');
  }
  final scheme = parsed.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') {
    throw const TranslatorEndpointException('仅支持 HTTPS 接口地址');
  }
  if (scheme == 'http' && !isLoopbackHost(parsed.host)) {
    throw const TranslatorEndpointException('非本机地址必须使用 HTTPS');
  }
  var path = parsed.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (!path.endsWith('/chat/completions')) {
    path = '$path/chat/completions';
  }
  return parsed.replace(path: path, query: null, fragment: null);
}

final RegExp _kanaOrHangulPattern = RegExp(
  r'[\u3040-\u30FF\u31F0-\u31FF\uAC00-\uD7AF\u1100-\u11FF]',
);
final RegExp _cjkPattern = RegExp(r'[\u4E00-\u9FFF]');
final RegExp _latinPattern = RegExp(r'[A-Za-z]');
final RegExp _thinkBlockPattern = RegExp(
  r'<think>.*?</think>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _controlTagPattern = RegExp(r'<\|[^|>]+\|>');
final RegExp _multiWhitespacePattern = RegExp(r'\s+');
final RegExp _cachePunctPattern = RegExp(
  r'[.,!?;:、。，．；：！？…—–～~「」『』“”‘’"\(\)\[\]{}]+',
);
final RegExp _edgeApostrophePattern = RegExp(r"(^|\s)'+|'+(\s|$)");

/// Normalizes case, redundant punctuation, and whitespace so sliding-window
/// punctuation flips do not trigger spurious re-translations or cache misses.
String normalizeSubtitleCacheKey(String text) {
  var value = text.toLowerCase().trim();
  value = value.replaceAll(_cachePunctPattern, ' ');
  value = value.replaceAll(_edgeApostrophePattern, ' ');
  value = value.replaceAll(_multiWhitespacePattern, ' ').trim();
  return value;
}

/// Optional lightweight context supplied to translation requests so pronouns,
/// domain terms, and mid-sentence partial prefixes stay consistent.
class SubtitleTranslationContext {
  const SubtitleTranslationContext({
    this.mediaTitle = '',
    this.recentPairs = const [],
    this.previousPartialTarget = '',
  });

  final String mediaTitle;
  final List<({String source, String target})> recentPairs;
  final String previousPartialTarget;

  bool get isEmpty =>
      mediaTitle.trim().isEmpty &&
      recentPairs.isEmpty &&
      previousPartialTarget.trim().isEmpty;
}

/// Returns true when a finalized caption should skip translation into Simplified
/// Chinese (e.g. already predominantly Mandarin Chinese, or pure punctuation).
bool shouldSkipSubtitleTranslation(
  String text, {
  required String sourceLang,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return true;
  final lang = sourceLang.trim().toLowerCase();
  final cjkCount = _cjkPattern.allMatches(trimmed).length;
  final latinCount = _latinPattern.allMatches(trimmed).length;
  final kanaOrHangulCount = _kanaOrHangulPattern.allMatches(trimmed).length;
  final hasKanaOrHangul = kanaOrHangulCount > 0;
  if (cjkCount == 0 && latinCount == 0 && !hasKanaOrHangul) return true;
  // Skip isolated single-kana/hangul breath/noise hallucinations (e.g. `い` -> `好`).
  if (cjkCount == 0 && latinCount == 0 && kanaOrHangulCount <= 1) return true;
  if (lang == 'en' || lang == 'ja' || lang == 'ko' || lang == 'yue') {
    return false;
  }
  if (hasKanaOrHangul) return false;
  if (cjkCount > 0) {
    final totalLetters = cjkCount + latinCount;
    if (latinCount / totalLetters < 0.4) return true;
  }
  return false;
}

/// Returns true when an in-progress (partial) caption should trigger a
/// real-time translation update without spamming the API on tiny fragments.
bool shouldTranslatePartialSubtitle(
  String text, {
  required String sourceLang,
  String previousSentText = '',
}) {
  final trimmed = text.trim();
  if (shouldSkipSubtitleTranslation(trimmed, sourceLang: sourceLang)) {
    return false;
  }
  final prev = previousSentText.trim();
  if (prev == trimmed) return false;
  final normNext = normalizeSubtitleCacheKey(trimmed);
  if (normNext.isEmpty) return false;
  if (prev.isEmpty) {
    final compactLen = normNext.replaceAll(_multiWhitespacePattern, '').length;
    final hasDenseScript =
        _kanaOrHangulPattern.hasMatch(normNext) || _cjkPattern.hasMatch(normNext);
    return hasDenseScript ? compactLen >= 4 : compactLen >= 6;
  }
  final normPrev = normalizeSubtitleCacheKey(prev);
  // Ignore punctuation/casing-only churn from the sliding window.
  if (normPrev == normNext) return false;
  // If the sliding window revised earlier words instead of merely appending,
  // re-translate so the caption tracks the corrected meaning.
  if (!normNext.startsWith(normPrev) && !normPrev.startsWith(normNext)) {
    return true;
  }
  final deltaChars = (normNext.length - normPrev.length).abs();
  if (deltaChars >= 4) return true;
  final prevWords = normPrev.split(_multiWhitespacePattern).length;
  final nextWords = normNext.split(_multiWhitespacePattern).length;
  final deltaCompact =
      (normNext.replaceAll(_multiWhitespacePattern, '').length -
              normPrev.replaceAll(_multiWhitespacePattern, '').length)
          .abs();
  return (nextWords != prevWords) && deltaCompact >= 2;
}

/// Cleans LLM response text down to a single-line subtitle string.
String cleanTranslatedSubtitle(String raw) {
  var text = raw.replaceAll(_thinkBlockPattern, '');
  text = text.replaceAll(_controlTagPattern, '');
  text = text.replaceAll(_multiWhitespacePattern, ' ').trim();
  if (text.length >= 2) {
    const pairs = [
      ('"', '"'),
      ("'", "'"),
      ('“', '”'),
      ('「', '」'),
      ('『', '』'),
    ];
    for (final (open, close) in pairs) {
      if (text.startsWith(open) && text.endsWith(close)) {
        text = text.substring(open.length, text.length - close.length).trim();
        break;
      }
    }
  }
  return text;
}

/// Minimal abstraction used by [LocalAsrController].
abstract class SubtitleTranslator extends ChangeNotifier {
  TranslatorStatusKind get status;
  String? get statusHint;
  bool get hasCredentials;
  bool get isCircuitOpen;

  void updateConfig({
    TranslatorProviderPreset? preset,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool clearApiKey = false,
  });

  /// Requests translation of a finalized caption sentence.
  ///
  /// Uses a latest-wins single slot; returning `null` means skipped, cancelled,
  /// backed off, or failed without throwing.
  Future<String?> translateFinal({
    required String text,
    required String sourceLang,
    required int epoch,
    required int seq,
    SubtitleTranslationContext? context,
  });

  /// Cancels any active request and drops any queued sentence (seek / reset).
  void cancelPending();

  /// Resets auth/quota/rate-limit circuit breaker (e.g. toggle off → on).
  void resetCircuitBreaker();
}

class _PendingTranslation {
  _PendingTranslation({
    required this.text,
    required this.sourceLang,
    required this.epoch,
    required this.seq,
    required this.context,
    required this.completer,
  });

  final String text;
  final String sourceLang;
  final int epoch;
  final int seq;
  final SubtitleTranslationContext? context;
  final Completer<String?> completer;
}

/// OpenAI/DeepSeek-compatible HTTP subtitle translator powered by `dio`.
///
/// Guarantees:
/// - Never logs or returns full API keys or raw Authorization headers;
/// - Enforces HTTPS (except loopback for local Ollama/LM Studio);
/// - Cancels stale in-flight requests on new sentences, seek, or disable;
/// - Trips a circuit breaker on 401/402/403 and backs off on 429/network errors.
class OpenAiSubtitleTranslator extends SubtitleTranslator {
  OpenAiSubtitleTranslator({
    Dio? dio,
    this._preset = TranslatorProviderPreset.deepseek,
    String baseUrl = 'https://api.deepseek.com',
    String model = 'deepseek-flash',
    String apiKey = '',
    DateTime Function()? now,
  }) : _ownsDio = dio == null,
       _dio = dio ?? _createDefaultDio(),
       _baseUrl = baseUrl.trim(),
       _model = model.trim(),
       _apiKey = apiKey.trim(),
       _now = now ?? DateTime.now;

  static const int _maxCacheEntries = 256;
  static const List<Duration> _backoffSteps = [
    Duration(seconds: 3),
    Duration(seconds: 8),
    Duration(seconds: 20),
  ];
  static const String _systemPrompt =
      '你是实时视频字幕翻译器。仅将最新字幕句准确、自然地译为简体中文，不要解释、不要加引号、前缀或多余换行。';

  static Dio _createDefaultDio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 6),
      sendTimeout: const Duration(seconds: 4),
      responseType: ResponseType.json,
    ),
  );

  final bool _ownsDio;
  final Dio _dio;
  final DateTime Function() _now;
  final LinkedHashMap<String, String> _cache = LinkedHashMap<String, String>();

  TranslatorProviderPreset _preset;
  String _baseUrl;
  String _model;
  String _apiKey;
  TranslatorStatusKind _status = TranslatorStatusKind.idle;
  String? _statusHint;
  bool _circuitOpen = false;
  int _consecutiveFailures = 0;
  DateTime? _backoffUntil;
  CancelToken? _activeCancel;
  bool _inFlight = false;
  _PendingTranslation? _pending;
  int _generation = 0;
  bool _disposed = false;

  @override
  TranslatorStatusKind get status => _status;

  @override
  String? get statusHint => _statusHint;

  @override
  bool get hasCredentials => !_preset.requiresApiKey || _apiKey.isNotEmpty;

  @override
  bool get isCircuitOpen => _circuitOpen;

  String get baseUrl => _baseUrl;
  String get model => _model;
  TranslatorProviderPreset get preset => _preset;

  @override
  void updateConfig({
    TranslatorProviderPreset? preset,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool clearApiKey = false,
  }) {
    var resetBreaker = false;
    var clearCache = false;
    if (preset != null && preset != _preset) {
      _preset = preset;
      resetBreaker = true;
      clearCache = true;
    }
    if (baseUrl != null) {
      final next = baseUrl.trim();
      if (next != _baseUrl) {
        _baseUrl = next;
        resetBreaker = true;
        clearCache = true;
      }
    }
    if (model != null) {
      final next = model.trim();
      if (next != _model) {
        _model = next;
        resetBreaker = true;
        clearCache = true;
      }
    }
    if (clearApiKey) {
      if (_apiKey.isNotEmpty) {
        _apiKey = '';
        resetBreaker = true;
      }
    } else if (apiKey != null) {
      final next = apiKey.trim();
      if (next != _apiKey) {
        _apiKey = next;
        resetBreaker = true;
      }
    }
    if (clearCache) _cache.clear();
    if (resetBreaker) {
      _circuitOpen = false;
      _consecutiveFailures = 0;
      _backoffUntil = null;
      _setStatus(
        hasCredentials
            ? TranslatorStatusKind.idle
            : TranslatorStatusKind.missingKey,
        hasCredentials ? null : '需配置密钥',
      );
    } else {
      _notify();
    }
  }

  @override
  void resetCircuitBreaker() {
    _circuitOpen = false;
    _consecutiveFailures = 0;
    _backoffUntil = null;
    _setStatus(
      hasCredentials
          ? TranslatorStatusKind.idle
          : TranslatorStatusKind.missingKey,
      hasCredentials ? null : '需配置密钥',
    );
  }

  @override
  void cancelPending() {
    _generation++;
    _activeCancel?.cancel('cancelled');
    _activeCancel = null;
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.completer.isCompleted) {
      pending.completer.complete(null);
    }
    if (_status == TranslatorStatusKind.translating) {
      _setStatus(TranslatorStatusKind.idle, null);
    }
  }

  @override
  Future<String?> translateFinal({
    required String text,
    required String sourceLang,
    required int epoch,
    required int seq,
    SubtitleTranslationContext? context,
  }) {
    if (_disposed) return Future<String?>.value(null);
    final trimmed = text.trim();
    if (shouldSkipSubtitleTranslation(trimmed, sourceLang: sourceLang)) {
      return Future<String?>.value(null);
    }
    if (!hasCredentials) {
      _setStatus(TranslatorStatusKind.missingKey, '需配置密钥');
      return Future<String?>.value(null);
    }
    if (_circuitOpen) {
      return Future<String?>.value(null);
    }
    final backoffUntil = _backoffUntil;
    if (backoffUntil != null && _now().isBefore(backoffUntil)) {
      return Future<String?>.value(null);
    }
    if (_model.isEmpty) {
      _setStatus(TranslatorStatusKind.invalidEndpoint, '未设置模型');
      return Future<String?>.value(null);
    }
    final normKey = normalizeSubtitleCacheKey(trimmed);
    final key = '$sourceLang|$_model|${normKey.isEmpty ? trimmed : normKey}';
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return Future<String?>.value(cached);
    }

    // Cancel stale in-flight/queued item so only the latest sentence runs.
    final prev = _pending;
    _pending = null;
    if (prev != null && !prev.completer.isCompleted) {
      prev.completer.complete(null);
    }
    _activeCancel?.cancel('superseded');
    final completer = Completer<String?>();
    _pending = _PendingTranslation(
      text: trimmed,
      sourceLang: sourceLang,
      epoch: epoch,
      seq: seq,
      context: context,
      completer: completer,
    );
    if (!_inFlight) {
      unawaited(_drainQueue());
    }
    return completer.future;
  }

  Future<void> _drainQueue() async {
    _inFlight = true;
    try {
      while (!_disposed && _pending != null) {
        final item = _pending!;
        _pending = null;
        final gen = _generation;
        final result = await _performRequest(item, gen);
        if (!item.completer.isCompleted) {
          item.completer.complete(result);
        }
      }
    } finally {
      _inFlight = false;
    }
  }

  static String _sanitizePromptSnippet(String raw, {int maxChars = 80}) {
    final cleaned = raw.replaceAll(_multiWhitespacePattern, ' ').trim();
    if (cleaned.length <= maxChars) return cleaned;
    return cleaned.substring(0, maxChars).trim();
  }

  String _buildSystemPrompt({
    required String text,
    SubtitleTranslationContext? context,
  }) {
    final buffer = StringBuffer(_systemPrompt);
    if (context != null) {
      final title = _sanitizePromptSnippet(context.mediaTitle, maxChars: 80);
      if (title.isNotEmpty) {
        buffer.write(' 视频背景：「$title」。');
      }
      final prevTarget = _sanitizePromptSnippet(
        context.previousPartialTarget,
        maxChars: 120,
      );
      if (prevTarget.isNotEmpty) {
        buffer.write(' 当前句上一版草译：「$prevTarget」。续译时尽量沿用其前半句用词，仅向后补全或修正明显误译。');
      }
    }
    final glossaryHint = formatBuiltinGlossaryHint(
      text: text,
      context: context,
    );
    if (glossaryHint.isNotEmpty) {
      buffer.write(glossaryHint);
    }
    return buffer.toString();
  }

  Map<String, Object?> _requestPayload({
    required Uri uri,
    required String text,
    required double temperature,
    required int maxTokens,
    SubtitleTranslationContext? context,
  }) {
    final isDeepSeek =
        _preset == TranslatorProviderPreset.deepseek ||
        uri.host.toLowerCase().endsWith('deepseek.com');
    final promptText = normalizeBuiltinAsrHomophones(text);
    final messages = <Map<String, String>>[
      {
        'role': 'system',
        'content': _buildSystemPrompt(text: promptText, context: context),
      },
    ];
    final pairs = context?.recentPairs;
    if (pairs != null && pairs.isNotEmpty) {
      final start = pairs.length > 2 ? pairs.length - 2 : 0;
      for (var i = start; i < pairs.length; i++) {
        final pair = pairs[i];
        final src = pair.source.trim();
        final dst = pair.target.trim();
        if (src.isEmpty || dst.isEmpty) continue;
        messages.add({'role': 'user', 'content': src});
        messages.add({'role': 'assistant', 'content': dst});
      }
    }
    messages.add({'role': 'user', 'content': promptText});
    return {
      'model': _model,
      'temperature': temperature,
      'max_tokens': maxTokens,
      'stream': false,
      // DeepSeek V4.1 Flash / V4 Pro enable thinking by default; disabling it
      // keeps subtitle translation fast (~200-300ms) and avoids empty content.
      if (isDeepSeek) 'thinking': const {'type': 'disabled'},
      'messages': messages,
    };
  }

  Future<String?> _performRequest(_PendingTranslation item, int gen) async {
    Uri uri;
    try {
      uri = resolveChatCompletionsUri(_baseUrl);
    } on TranslatorEndpointException catch (error) {
      _circuitOpen = true;
      _setStatus(TranslatorStatusKind.invalidEndpoint, error.message);
      return null;
    }

    final cancelToken = CancelToken();
    _activeCancel = cancelToken;
    _setStatus(TranslatorStatusKind.translating, null);
    try {
      final response = await _dio.postUri<dynamic>(
        uri,
        data: _requestPayload(
          uri: uri,
          text: item.text,
          temperature: 0.1,
          maxTokens: 160,
          context: item.context,
        ),
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            if (_apiKey.isNotEmpty) 'Authorization': 'Bearer $_apiKey',
          },
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 6),
        ),
        cancelToken: cancelToken,
      );
      if (_disposed || gen != _generation || cancelToken.isCancelled) {
        return null;
      }
      final raw = _extractContent(response.data);
      final cleaned = cleanTranslatedSubtitle(raw);
      _consecutiveFailures = 0;
      _backoffUntil = null;
      _setStatus(TranslatorStatusKind.idle, null);
      if (cleaned.isEmpty) return null;
      final normKey = normalizeSubtitleCacheKey(item.text);
      final cacheKey =
          '${item.sourceLang}|$_model|${normKey.isEmpty ? item.text : normKey}';
      _cache.remove(cacheKey);
      _cache[cacheKey] = cleaned;
      while (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      return cleaned;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || _disposed || gen != _generation) {
        return null;
      }
      _handleDioError(error);
      return null;
    } catch (_) {
      if (_disposed || gen != _generation) return null;
      _tripBackoff(TranslatorStatusKind.networkError, '翻译失败');
      return null;
    } finally {
      if (identical(_activeCancel, cancelToken)) {
        _activeCancel = null;
      }
    }
  }

  void _handleDioError(DioException error) {
    final code = error.response?.statusCode;
    if (code == 401 || code == 403) {
      _circuitOpen = true;
      _setStatus(TranslatorStatusKind.authError, '密钥无效');
      return;
    }
    if (code == 402) {
      _circuitOpen = true;
      _setStatus(TranslatorStatusKind.quotaError, '余额不足');
      return;
    }
    if (code == 429) {
      _tripBackoff(TranslatorStatusKind.rateLimited, '请求过频');
      return;
    }
    if (code == 404) {
      _circuitOpen = true;
      _setStatus(TranslatorStatusKind.invalidEndpoint, '接口或模型不存在');
      return;
    }
    _tripBackoff(TranslatorStatusKind.networkError, '翻译超时');
  }

  void _tripBackoff(TranslatorStatusKind kind, String hint) {
    final idx = _consecutiveFailures.clamp(0, _backoffSteps.length - 1);
    _consecutiveFailures++;
    _backoffUntil = _now().add(_backoffSteps[idx]);
    _setStatus(kind, hint);
  }

  /// Sends a tiny probe sentence to verify endpoint URL, model, and API key.
  Future<TranslatorTestResult> testConnection({String? apiKeyOverride}) async {
    Uri uri;
    try {
      uri = resolveChatCompletionsUri(_baseUrl);
    } on TranslatorEndpointException catch (error) {
      return TranslatorTestResult(ok: false, message: error.message);
    }
    if (_model.isEmpty) {
      return const TranslatorTestResult(ok: false, message: '请先填写模型名称');
    }
    final key = (apiKeyOverride ?? _apiKey).trim();
    if (_preset.requiresApiKey && key.isEmpty) {
      return const TranslatorTestResult(ok: false, message: '请先填写 API Key');
    }
    final watch = Stopwatch()..start();
    try {
      final response = await _dio.postUri<dynamic>(
        uri,
        data: _requestPayload(
          uri: uri,
          text: 'Hello',
          temperature: 0.0,
          maxTokens: 32,
        ),
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            if (key.isNotEmpty) 'Authorization': 'Bearer $key',
          },
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      watch.stop();
      final text = cleanTranslatedSubtitle(_extractContent(response.data));
      if (text.isEmpty) {
        final exhaustedByThinking = _isReasoningTruncated(response.data);
        return TranslatorTestResult(
          ok: false,
          message: exhaustedByThinking
              ? '模型思考占满输出上限，请关闭思考或更换模型'
              : '接口未返回有效译文',
          latencyMs: watch.elapsedMilliseconds,
        );
      }
      return TranslatorTestResult(
        ok: true,
        message: '连接成功 · ${watch.elapsedMilliseconds} ms',
        latencyMs: watch.elapsedMilliseconds,
      );
    } on DioException catch (error) {
      final code = error.response?.statusCode;
      final message = switch (code) {
        401 || 403 => '密钥无效（HTTP $code）',
        402 => '账户余额不足（HTTP 402）',
        404 => '接口地址或模型不存在（HTTP 404）',
        429 => '请求过于频繁（HTTP 429）',
        _ when code != null => '服务异常（HTTP $code）',
        _ when error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.receiveTimeout ||
                error.type == DioExceptionType.sendTimeout =>
          '连接超时，请检查网络或地址',
        _ => '网络连接失败，请检查地址或代理',
      };
      return TranslatorTestResult(ok: false, message: message);
    } catch (_) {
      return const TranslatorTestResult(ok: false, message: '连接测试失败');
    }
  }

  static bool _isReasoningTruncated(dynamic data) {
    if (data is! Map) return false;
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return false;
    final first = choices.first;
    if (first is! Map) return false;
    final message = first['message'];
    final reasoning = message is Map ? message['reasoning_content'] : null;
    return first['finish_reason'] == 'length' &&
        reasoning is String &&
        reasoning.isNotEmpty;
  }

  static String _extractContent(dynamic data) {
    if (data is! Map) return '';
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return '';
    final first = choices.first;
    if (first is! Map) return '';
    final message = first['message'];
    if (message is Map && message['content'] is String) {
      return message['content'] as String;
    }
    if (first['text'] is String) return first['text'] as String;
    return '';
  }

  void _setStatus(TranslatorStatusKind kind, String? hint) {
    if (_status == kind && _statusHint == hint) return;
    _status = kind;
    _statusHint = hint;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelPending();
    if (_ownsDio) {
      _dio.close(force: true);
    }
    super.dispose();
  }
}
