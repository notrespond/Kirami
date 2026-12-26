import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/webview/vip_webview_service.dart';
import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';
import 'anime_http_client.dart';
import 'stream_resolver.dart';

const _sniffToken = 'pilipala-webview-sniff';
const _dynamicTimeout = Duration(seconds: 15);
const _navigationTimeout = Duration(seconds: 6);
const _clickDelay = Duration(milliseconds: 2800);
const _mp4Grace = Duration(milliseconds: 600);
const _unknownGrace = Duration(milliseconds: 1500);
const _idleTimeout = Duration(seconds: 30);
const _virtualWidth = 1280;
const _virtualHeight = 720;
const _minMp4Bytes = 1024 * 1024;
const _maxBlockedUrls = 64;

/// Hidden-WebView fallback for pages whose player URL is assembled by JS.
///
/// The engine keeps one WebView2 controller alive between tasks, captures
/// network responses for every frame through the local `webview_windows`
/// extension, and resets to `about:blank` after every task so a page can never
/// leave media playing in the background.
class WebViewSniffResolver implements VideoStreamResolver {
  WebViewSniffResolver(this.client);

  final AnimeHttpClient client;

  /// Releases the shared hidden controller when the experimental setting is
  /// turned off. The engine re-creates it lazily on the next sniff.
  static void disposeSharedEngine() => _SniffEngine.instance.dispose();

  /// Releases the hidden WebView2 controller once no sniff task is running
  /// (for instance when leaving the anime player).
  static void disposeIfIdle() => _SniffEngine.instance.disposeIfIdle();

  static ({bool hasController, bool initializing, bool hasActiveTask})
  get debugStats => (
    hasController: _SniffEngine.instance._controller != null,
    initializing: _SniffEngine.instance._initializing != null,
    hasActiveTask: _SniffEngine.instance._active != null,
  );

  void blockUrl(String url) => _SniffEngine.instance.blockUrl(url);

  @override
  Future<AnimeResolvedStream> resolve(
    String episodePageUrl,
    AnimeSource source, {
    CancelToken? cancelToken,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) {
      throw const AnimeStreamException('动态嗅探仅支持 Windows');
    }
    final pageUri = Uri.tryParse(episodePageUrl.trim());
    if (pageUri == null ||
        (pageUri.scheme != 'http' && pageUri.scheme != 'https')) {
      throw const AnimeStreamException('动态嗅探只支持 http/https 页面');
    }

    final result = await _SniffEngine.instance.sniff(
      pageUrl: episodePageUrl,
      source: source,
      client: client,
      cancelToken: cancelToken,
    );
    return AnimeResolvedStream(
      url: result.url,
      kind: result.kind,
      headers: result.headers,
      verifySsl: source.verifySsl,
    );
  }
}

/// Picks the first HLS URL, otherwise the first MP4 URL.
String? pickSniffedMediaUrl(Iterable<String> candidates) {
  String? mp4;
  final seen = <String>{};
  for (final raw in candidates) {
    final url = raw.trim();
    if (url.isEmpty || !seen.add(url) || !isDirectMediaUrl(url)) continue;
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.contains('.m3u8')) return url;
    mp4 ??= url;
  }
  return mp4;
}

/// One media candidate captured from the hidden WebView.
class SniffCandidate {
  const SniffCandidate({
    required this.url,
    required this.via,
    required this.frame,
    this.contentType = '',
    this.statusCode = 0,
    this.contentLength = 0,
    this.requestHeaders = const {},
  });

  final String url;

  /// `native`, `fetch`, `xhr`, `performance`, `dom` or `media-src`.
  final String via;

  /// URL of the document that reported the candidate. For native events this
  /// is the real `Referer` header (the frame that issued the request).
  final String frame;

  /// `Content-Type` from the native response. Empty for JS-only candidates.
  final String contentType;

  final int statusCode;
  final int contentLength;
  final Map<String, String> requestHeaders;

  /// Video/source elements and the HTMLMediaElement `src` setter are trusted
  /// even when the URL has no file extension (AGE uses an extensionless Akamai
  /// media URL). Fetch/XHR/performance candidates need a media hint.
  bool get fromMediaElement => via == 'dom' || via == 'media-src';

  bool get fromNative => via == 'native';

  SniffCandidate copyWith({
    String? contentType,
    int? contentLength,
    Map<String, String>? requestHeaders,
  }) => SniffCandidate(
    url: url,
    via: via,
    frame: frame,
    contentType: contentType ?? this.contentType,
    statusCode: statusCode,
    contentLength: contentLength ?? this.contentLength,
    requestHeaders: requestHeaders ?? this.requestHeaders,
  );
}

/// Picks a candidate using HLS → MP4 → extensionless media-element priority.
String? pickSniffedCandidate(Iterable<SniffCandidate> candidates) {
  SniffCandidate? mp4;
  SniffCandidate? extensionless;
  final seen = <String>{};
  for (final candidate in candidates) {
    final url = candidate.url.trim();
    if (url.isEmpty ||
        !seen.add(url) ||
        isAdLikeUrl(url) ||
        isFragmentUrl(url) ||
        isStaticAssetCandidate(candidate)) {
      continue;
    }
    if (isHlsCandidate(candidate)) return url;
    if (isMp4Candidate(candidate)) {
      if (candidate.contentLength > 0 &&
          candidate.contentLength < _minMp4Bytes) {
        continue;
      }
      mp4 ??= candidate;
      continue;
    }
    if (candidate.fromMediaElement) extensionless ??= candidate;
  }
  return mp4?.url ?? extensionless?.url;
}

/// Decodes a page message and returns its media candidate when the token
/// matches. Extensionless URLs are accepted only from media elements.
SniffCandidate? parseSniffCandidate(Object? message, {required String token}) {
  final data = _decodeSniffMessage(message, token: token);
  if (data == null) return null;
  final url = data['url']?.toString().trim() ?? '';
  if (url.isEmpty) return null;
  final via = data['via']?.toString().trim() ?? '';
  final frame = data['frame']?.toString().trim() ?? '';
  final parsed = Uri.tryParse(url);
  final isHttp =
      parsed != null && (parsed.scheme == 'http' || parsed.scheme == 'https');
  if (!isHttp ||
      isFragmentUrl(url) ||
      isAdLikeUrl(url) ||
      isStaticAssetUrl(url)) {
    return null;
  }
  final contentType = data['contentType']?.toString().trim() ?? '';
  final fromMediaElement = via == 'dom' || via == 'media-src';
  if (!fromMediaElement &&
      !isDirectMediaUrl(url) &&
      contentType.isEmpty &&
      !hasMediaHint(url)) {
    return null;
  }
  return SniffCandidate(
    url: url,
    via: via,
    frame: frame,
    contentType: contentType,
  );
}

/// Decodes a page message and returns its media URL when the token matches.
String? parseSniffMessage(Object? message, {required String token}) {
  final data = _decodeSniffMessage(message, token: token);
  if (data == null) return null;
  final url = data['url']?.toString().trim() ?? '';
  if (url.isEmpty || !isDirectMediaUrl(url) || isAdLikeUrl(url)) return null;
  return url;
}

Map<dynamic, dynamic>? _decodeSniffMessage(
  Object? message, {
  required String token,
}) {
  Map<dynamic, dynamic>? data;
  if (message is Map) {
    data = message;
  } else if (message is String) {
    try {
      final decoded = jsonDecode(message);
      if (decoded is Map) data = decoded;
    } catch (_) {}
  }
  if (data == null || data['token'] != token) return null;
  return data;
}

bool isHlsCandidate(SniffCandidate candidate) {
  final contentType = candidate.contentType.toLowerCase();
  final path = _path(candidate.url);
  return contentType.contains('mpegurl') || path.contains('.m3u8');
}

bool isMp4Candidate(SniffCandidate candidate) {
  final contentType = candidate.contentType.toLowerCase();
  final path = _path(candidate.url);
  return contentType.contains('video/mp4') ||
      contentType.contains('video/x-flv') ||
      contentType.contains('video/webm') ||
      path.contains('.mp4') ||
      path.contains('.flv');
}

bool isAdLikeUrl(String url) {
  final value = url.toLowerCase();
  return value.contains('adposter') ||
      value.contains('/ads/') ||
      value.contains('ad.') ||
      value.contains('loading.mp4') ||
      value.contains('preview') ||
      value.contains('promo') ||
      value.contains('/preroll') ||
      value.contains('10s.mp4') ||
      value.contains('cdn-cgi/rum') ||
      value.contains('/beacon') ||
      value.contains('/analytics') ||
      value.contains('/track');
}

bool isFragmentUrl(String url) {
  final path = _path(url);
  return path.endsWith('.ts') || path.endsWith('.m4s');
}

bool isStaticAssetUrl(String url) {
  final value = url.toLowerCase();
  // CDN URLs often put the real suffix in the query string, e.g.
  // `.../?bootstrap-icons.woff2?hash`; check the whole URL, not only `path`.
  return value.contains('.css') ||
      value.contains('.woff') ||
      value.contains('.ttf') ||
      value.contains('.svg') ||
      value.contains('.ico') ||
      value.contains('.js') ||
      value.contains('.mjs') ||
      value.contains('.json') ||
      value.contains('.map') ||
      value.contains('.png') ||
      value.contains('.jpg') ||
      value.contains('.jpeg') ||
      value.contains('.webp') ||
      value.contains('.gif');
}

bool isStaticAssetCandidate(SniffCandidate candidate) {
  if (!isStaticAssetUrl(candidate.url)) return false;
  final contentType = candidate.contentType.toLowerCase();
  return !(contentType.contains('mpegurl') ||
      contentType.startsWith('video/') ||
      contentType.contains('dash+xml'));
}

bool hasMediaHint(String url) {
  final value = url.toLowerCase();
  return value.contains('m3u8') ||
      value.contains('hls') ||
      value.contains('playlist') ||
      value.contains('manifest') ||
      value.contains('video') ||
      value.contains('/stream');
}

String _path(String url) => Uri.tryParse(url)?.path.toLowerCase() ?? '';

String? _resolveHttpUrl(Uri base, String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final parsed = Uri.tryParse(value);
  if (parsed == null) return null;
  final resolved = parsed.hasScheme ? parsed : base.resolveUri(parsed);
  if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
  return resolved.toString();
}

class SniffResult {
  const SniffResult({
    required this.url,
    required this.kind,
    required this.headers,
  });

  final String url;
  final AnimeStreamKind kind;
  final Map<String, String> headers;
}

class _SniffTask {
  _SniffTask({
    required this.id,
    required this.pageUrl,
    required this.source,
    required this.client,
    required this.cancelToken,
  });

  final int id;
  final String pageUrl;
  final AnimeSource source;
  final AnimeHttpClient client;
  final CancelToken? cancelToken;
  final completer = Completer<SniffResult>();
  final candidates = <String, SniffCandidate>{};
  final verifying = <String>{};
  final verified = <String, bool>{};
  SniffCandidate? bestMp4;
  SniffCandidate? bestUnknown;
  SniffCandidate? bestJsHls;
  Timer? deadlineTimer;
  Timer? clickTimer;
  Timer? retryClickTimer;
  Timer? drillTimer;
  Timer? secondDrillTimer;
  Timer? mp4Timer;
  Timer? unknownTimer;
  Timer? hlsGraceTimer;
  bool done = false;
  int drillAttempts = 0;
  bool drillRunning = false;

  void cancelTimers() {
    deadlineTimer?.cancel();
    clickTimer?.cancel();
    retryClickTimer?.cancel();
    drillTimer?.cancel();
    secondDrillTimer?.cancel();
    mp4Timer?.cancel();
    unknownTimer?.cancel();
    hlsGraceTimer?.cancel();
  }
}

class _SniffEngine {
  _SniffEngine._();

  static final instance = _SniffEngine._();

  WebviewController? _controller;
  StreamSubscription<WebResourceResponse>? _nativeSub;
  StreamSubscription<dynamic>? _jsSub;
  Future<WebviewController>? _initializing;
  Future<void>? _resetFuture;
  _SniffTask? _active;
  Timer? _idleTimer;
  int _sequence = 0;
  int _engineEpoch = 0;
  bool _suspended = false;
  bool _nativeMonitorEnabled = false;
  bool _disposeWhenIdle = false;
  final _blockedUrls = <String>{};

  Future<SniffResult> sniff({
    required String pageUrl,
    required AnimeSource source,
    required AnimeHttpClient client,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const AnimeStreamException('请求已取消');
    }
    _disposeWhenIdle = false;
    _idleTimer?.cancel();
    await _preemptActive();
    if (cancelToken?.isCancelled ?? false) {
      throw const AnimeStreamException('请求已取消');
    }

    final task = _SniffTask(
      id: ++_sequence,
      pageUrl: pageUrl,
      source: source,
      client: client,
      cancelToken: cancelToken,
    );
    _active = task;
    cancelToken?.whenCancel.then((_) {
      _fail(task, const AnimeStreamException('请求已取消'));
    });
    debugPrint('[anime-sniff] stage=start task=${task.id} url=$pageUrl');

    try {
      final controller = await _ensureController();
      if (_suspended && identical(_controller, controller)) {
        _suspended = false;
        try {
          await controller.resume();
        } catch (error) {
          debugPrint('[anime-sniff] resume failed: $error');
        }
      }
      if (task.done || (cancelToken?.isCancelled ?? false)) {
        if (!task.done) {
          _fail(task, const AnimeStreamException('请求已取消'));
        }
        return await task.completer.future;
      }

      task.deadlineTimer = Timer(_dynamicTimeout, () {
        _fail(task, const AnimeStreamException('动态嗅探超时（15 秒）'));
      });
      task.clickTimer = Timer(_clickDelay, () {
        if (!task.done && task.candidates.isEmpty) {
          unawaited(_nudge(controller));
        }
      });
      task.retryClickTimer = Timer(const Duration(milliseconds: 5500), () {
        if (!task.done &&
            task.bestJsHls == null &&
            task.bestMp4 == null &&
            task.bestUnknown == null) {
          unawaited(_nudge(controller));
        }
      });
      task.drillTimer = Timer(const Duration(seconds: 4), () {
        if (!task.done &&
            task.bestMp4 == null &&
            task.bestUnknown == null &&
            task.candidates.isEmpty) {
          unawaited(_drillIframes(task, controller));
        }
      });
      task.secondDrillTimer = Timer(const Duration(seconds: 8), () {
        if (!task.done && task.candidates.isEmpty) {
          unawaited(_drillIframes(task, controller));
        }
      });

      try {
        await controller.loadUrl(task.pageUrl).timeout(_navigationTimeout);
      } on TimeoutException {
        debugPrint(
          '[anime-sniff] stage=top navigation timeout task=${task.id}',
        );
      } catch (error) {
        if (!task.done) _fail(task, AnimeStreamException('动态嗅探加载失败：$error'));
      }
      return await task.completer.future;
    } catch (error) {
      if (!task.done) _fail(task, AnimeStreamException('动态嗅探失败：$error'));
      return task.completer.future;
    }
  }

  Future<void> _preemptActive() async {
    final previous = _active;
    if (previous != null) {
      if (!previous.completer.isCompleted) {
        previous.completer.completeError(
          const AnimeStreamException('嗅探任务已被新的请求抢占'),
        );
      }
      if (!previous.done) {
        previous.done = true;
        previous.cancelTimers();
      }
    }
    await _resetPage();
  }

  Future<WebviewController> _ensureController() {
    final existing = _controller;
    if (existing != null) return Future.value(existing);
    final inflight = _initializing;
    if (inflight != null) return inflight;
    final epoch = _engineEpoch;
    late final Future<WebviewController> future;
    future = _createController(epoch).whenComplete(() {
      if (identical(_initializing, future)) _initializing = null;
    });
    _initializing = future;
    return future;
  }

  Future<WebviewController> _createController(int epoch) async {
    await VipWebviewService.initialize();
    if (epoch != _engineEpoch) {
      throw const AnimeStreamException('动态嗅探已关闭');
    }
    final controller = WebviewController();
    try {
      await controller.initialize();
      if (epoch != _engineEpoch) {
        throw const AnimeStreamException('动态嗅探已关闭');
      }
      await controller.setUserAgent(ApiConstants.userAgent);
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      final sized = await controller.setVirtualSize(
        _virtualWidth,
        _virtualHeight,
      );
      final muted = await controller.setMuted(true);
      await controller.addScriptToExecuteOnDocumentCreated(_captureScript);
      if (epoch != _engineEpoch) {
        throw const AnimeStreamException('动态嗅探已关闭');
      }
      final nativeSub = controller.webResourceResponse.listen(
        _onNativeResponse,
      );
      final jsSub = controller.webMessage.listen(_onJsMessage);
      final nativeMonitor = await controller.setNetworkMonitorEnabled(true);
      final resourceBlocked = await controller.setSniffResourceBlockingEnabled(
        true,
      );
      if (epoch != _engineEpoch) {
        unawaited(nativeSub.cancel());
        unawaited(jsSub.cancel());
        throw const AnimeStreamException('动态嗅探已关闭');
      }
      _nativeSub = nativeSub;
      _jsSub = jsSub;
      _nativeMonitorEnabled = nativeMonitor;
      _suspended = false;
      _controller = controller;
      debugPrint(
        '[anime-sniff] engine ready size=$sized muted=$muted '
        'native=$_nativeMonitorEnabled blocked=$resourceBlocked',
      );
      return controller;
    } catch (error) {
      try {
        await controller.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  void _onNativeResponse(WebResourceResponse response) {
    final task = _active;
    if (task == null || task.done) return;
    final candidate = SniffCandidate(
      url: response.url,
      via: 'native',
      frame: _headerValue(response.requestHeaders, 'Referer') ?? task.pageUrl,
      contentType: response.contentType,
      statusCode: response.statusCode,
      contentLength: int.tryParse(response.contentLength) ?? 0,
      requestHeaders: response.requestHeaders,
    );
    debugPrint(
      '[anime-sniff] native status=${candidate.statusCode} '
      'type=${candidate.contentType} len=${candidate.contentLength} '
      'url=${candidate.url}',
    );
    _consider(task, candidate);
  }

  void _onJsMessage(Object? message) {
    final task = _active;
    if (task == null || task.done) return;
    final candidate = parseSniffCandidate(message, token: _sniffToken);
    if (candidate != null) _consider(task, candidate);
  }

  void _consider(_SniffTask task, SniffCandidate candidate) {
    if (task.done || candidate.url.isEmpty) return;
    final url = candidate.url;
    if (_blockedUrls.contains(url)) {
      debugPrint('[anime-sniff] skip blocked url=$url');
      return;
    }
    if (isFragmentUrl(url) || isAdLikeUrl(url)) {
      debugPrint('[anime-sniff] skip ad/fragment url=$url');
      return;
    }
    if (isStaticAssetCandidate(candidate)) {
      debugPrint(
        '[anime-sniff] skip static url=$url type=${candidate.contentType}',
      );
      return;
    }
    if (candidate.statusCode >= 400) {
      debugPrint(
        '[anime-sniff] candidate status=${candidate.statusCode} '
        'url=$url rejected',
      );
      return;
    }
    task.candidates[url] = candidate;

    if (isHlsCandidate(candidate)) {
      debugPrint(
        '[anime-sniff] candidate HLS url=$url '
        'type=${candidate.contentType} via=${candidate.via}',
      );
      if (candidate.fromNative) {
        _complete(task, candidate, AnimeStreamKind.hls);
        return;
      }
      // A JS fetch hook fires before the response. Give the native monitor a
      // short grace so the final result carries the real request headers
      // instead of the inferred document Referer/UA.
      task.bestJsHls ??= candidate;
      task.hlsGraceTimer ??= Timer(const Duration(milliseconds: 400), () {
        if (!task.done && task.bestJsHls != null) {
          _complete(task, task.bestJsHls!, AnimeStreamKind.hls);
        }
      });
      return;
    }
    if (isMp4Candidate(candidate)) {
      if (candidate.contentLength > 0 &&
          candidate.contentLength < _minMp4Bytes) {
        debugPrint(
          '[anime-sniff] candidate mp4 too small '
          'length=${candidate.contentLength} url=$url',
        );
        return;
      }
      if (task.bestMp4 == null ||
          candidate.contentLength > task.bestMp4!.contentLength) {
        task.bestMp4 = candidate;
      }
      task.mp4Timer ??= Timer(_mp4Grace, () {
        if (!task.done && task.bestMp4 != null) {
          _complete(task, task.bestMp4!, AnimeStreamKind.mp4);
        }
      });
      return;
    }

    final contentType = candidate.contentType.toLowerCase();
    final needsVerify =
        contentType.contains('octet-stream') ||
        contentType.contains('text/plain') ||
        (contentType.isEmpty && !candidate.fromMediaElement);
    if (needsVerify) {
      unawaited(_verifyCandidate(task, candidate));
      return;
    }
    if (candidate.fromMediaElement || candidate.fromNative) {
      if (task.bestUnknown == null) {
        task.bestUnknown = candidate;
        task.unknownTimer ??= Timer(_unknownGrace, () {
          if (!task.done && task.bestUnknown != null) {
            _complete(task, task.bestUnknown!, AnimeStreamKind.unknown);
          }
        });
      }
    }
  }

  Future<void> _verifyCandidate(
    _SniffTask task,
    SniffCandidate candidate,
  ) async {
    if (task.done || task.verifying.contains(candidate.url)) return;
    task.verifying.add(candidate.url);
    try {
      final headers = _headersFor(task, candidate);
      headers['Range'] = 'bytes=0-255';
      final response = await task.client
          .get(
            candidate.url,
            headers: headers,
            cancelToken: task.cancelToken,
            timeout: const Duration(seconds: 4),
            verifySsl: task.source.verifySsl,
          )
          .timeout(const Duration(seconds: 5));
      final contentType = _headerValue(response.headers, 'Content-Type') ?? '';
      final looksHls =
          response.text.contains('#EXTM3U') ||
          contentType.toLowerCase().contains('mpegurl');
      task.verified[candidate.url] = looksHls;
      if (looksHls && !task.done) {
        _complete(
          task,
          candidate.copyWith(contentType: contentType),
          AnimeStreamKind.hls,
        );
      } else if (!task.done &&
          (candidate.fromMediaElement || candidate.fromNative) &&
          task.bestUnknown == null) {
        // An extensionless MP4/FLV served as octet-stream is still playable;
        // keep it as the last-resort candidate.
        task.bestUnknown = candidate.copyWith(contentType: contentType);
        task.unknownTimer ??= Timer(_unknownGrace, () {
          if (!task.done && task.bestUnknown != null) {
            _complete(task, task.bestUnknown!, AnimeStreamKind.unknown);
          }
        });
      }
    } on AnimeHttpException catch (error) {
      debugPrint(
        '[anime-sniff] verify failed url=${candidate.url} '
        'status=${error.statusCode} message=${error.message}',
      );
    } catch (error) {
      debugPrint('[anime-sniff] verify error url=${candidate.url}: $error');
    } finally {
      task.verifying.remove(candidate.url);
    }
  }

  Future<void> _drillIframes(
    _SniffTask task,
    WebviewController controller,
  ) async {
    if (task.done || task.drillRunning || task.drillAttempts >= 2) return;
    task.drillRunning = true;
    task.drillAttempts++;
    try {
      final frames = await _iframeUrls(controller, Uri.parse(task.pageUrl));
      debugPrint(
        '[anime-sniff] stage=iframe-drill task=${task.id} '
        'attempt=${task.drillAttempts} frames=$frames',
      );
      for (final frame in frames.take(2)) {
        if (task.done) return;
        try {
          await controller.loadUrl(frame).timeout(_navigationTimeout);
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          if (task.done) return;
          await _nudge(controller);
          await Future<void>.delayed(const Duration(milliseconds: 1000));
        } catch (error) {
          debugPrint('[anime-sniff] iframe drill failed $frame: $error');
        }
      }
    } finally {
      task.drillRunning = false;
    }
  }

  Future<void> _nudge(WebviewController controller) async {
    try {
      await controller.executeScript(_nudgeScript);
      debugPrint('[anime-sniff] stage=click');
    } catch (error) {
      debugPrint('[anime-sniff] click failed: $error');
    }
  }

  Future<List<String>> _iframeUrls(
    WebviewController controller,
    Uri base,
  ) async {
    try {
      final result = await controller.executeScript(_iframeScript);
      if (result is! List) return const [];
      final urls = <String>[];
      for (final value in result) {
        if (value is! String) continue;
        final resolved = _resolveHttpUrl(base, value);
        if (resolved != null && !isAdLikeUrl(resolved)) urls.add(resolved);
      }
      return urls;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _complete(
    _SniffTask task,
    SniffCandidate candidate,
    AnimeStreamKind kind,
  ) async {
    if (task.done) return;
    task.done = true;
    task.cancelTimers();
    try {
      final headers = await _buildHeaders(task, candidate);
      // A newer task may have preempted us while getCookies was in flight.
      if (!identical(_active, task)) return;
      _active = null;
      final result = SniffResult(
        url: candidate.url,
        kind: kind,
        headers: headers,
      );
      debugPrint(
        '[anime-sniff] hit task=${task.id} kind=${kind.name} '
        'url=${candidate.url} '
        'referer=${_headerValue(headers, 'Referer')} '
        'type=${candidate.contentType} via=${candidate.via}',
      );
      if (!task.completer.isCompleted) task.completer.complete(result);
    } catch (error) {
      final stillActive = identical(_active, task);
      if (stillActive) _active = null;
      if (!task.completer.isCompleted) {
        task.completer.completeError(AnimeStreamException('动态嗅探结果处理失败：$error'));
      }
      if (!stillActive) return;
    }
    if (_disposeWhenIdle && _active == null) {
      _disposeWhenIdle = false;
      dispose();
      return;
    }
    unawaited(_resetPage(suspendIfIdle: true));
    _scheduleIdle();
  }

  void _fail(_SniffTask task, Object error) {
    if (task.done) return;
    task.done = true;
    task.cancelTimers();
    final stillActive = identical(_active, task);
    if (stillActive) _active = null;
    final summary = task.candidates.values
        .take(8)
        .map((c) => '${c.url} [${c.contentType}]')
        .join(' | ');
    debugPrint(
      '[anime-sniff] fail task=${task.id} error=$error '
      'candidates=${task.candidates.length} $summary',
    );
    if (!task.completer.isCompleted) task.completer.completeError(error);
    if (!stillActive) return;
    if (_disposeWhenIdle && _active == null) {
      _disposeWhenIdle = false;
      dispose();
      return;
    }
    unawaited(_resetPage(suspendIfIdle: true));
    _scheduleIdle();
  }

  Map<String, String> _headersFor(_SniffTask task, SniffCandidate candidate) {
    final keyPattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");
    final headers = <String, String>{};
    void put(String key, String value) {
      final cleanKey = key.trim();
      final trimmed = value.trim();
      if (cleanKey.isEmpty ||
          !keyPattern.hasMatch(cleanKey) ||
          trimmed.isEmpty ||
          trimmed.contains('\r') ||
          trimmed.contains('\n') ||
          trimmed.contains('\u0000')) {
        return;
      }
      headers[cleanKey] = trimmed;
    }

    task.source.headers.forEach((key, value) {
      put(_canonicalHeader(key.toLowerCase()), value);
    });
    for (final entry in candidate.requestHeaders.entries) {
      final lower = entry.key.toLowerCase();
      if (lower == 'referer' ||
          lower == 'origin' ||
          lower == 'user-agent' ||
          lower == 'cookie') {
        put(_canonicalHeader(lower), entry.value);
      }
    }
    final frame = candidate.frame.isNotEmpty ? candidate.frame : task.pageUrl;
    if (_headerValue(headers, 'Referer') == null) {
      put('Referer', frame);
    }
    if (_headerValue(headers, 'User-Agent') == null) {
      put('User-Agent', ApiConstants.userAgent);
    }
    if (_headerValue(headers, 'Origin') == null) {
      final origin = Uri.tryParse(frame)?.origin;
      if (origin != null && origin != 'null') put('Origin', origin);
    }
    return headers;
  }

  Future<Map<String, String>> _buildHeaders(
    _SniffTask task,
    SniffCandidate candidate,
  ) async {
    final headers = _headersFor(task, candidate);
    final controller = _controller;
    if (controller != null) {
      try {
        final cookies = (await controller
                .getCookies(candidate.url)
                .timeout(const Duration(seconds: 2)))
            .replaceAll(RegExp(r'[\r\n\x00]'), '')
            .trim();
        if (cookies.isNotEmpty) headers['Cookie'] = cookies;
      } catch (error) {
        debugPrint('[anime-sniff] cookies failed: $error');
      }
    }
    return headers;
  }

  Future<void> _resetPage({bool suspendIfIdle = false}) {
    final controller = _controller;
    if (controller == null) return Future.value();
    final previous = _resetFuture ?? Future.value();
    final next = previous.then((_) async {
      try {
        await controller
            .loadUrl('about:blank')
            .timeout(const Duration(seconds: 2));
        if (suspendIfIdle &&
            _active == null &&
            identical(_controller, controller) &&
            !_suspended) {
          _suspended = true;
          await controller.suspend();
        }
      } catch (error) {
        debugPrint('[anime-sniff] reset failed: $error');
      }
    });
    _resetFuture = next;
    return next;
  }

  void _scheduleIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleTimeout, dispose);
  }

  void blockUrl(String url) {
    if (url.trim().isEmpty) return;
    _blockedUrls.add(url.trim());
    while (_blockedUrls.length > _maxBlockedUrls) {
      _blockedUrls.remove(_blockedUrls.first);
    }
  }

  void disposeIfIdle() {
    if (_active == null) {
      dispose();
    } else {
      _disposeWhenIdle = true;
    }
  }

  void dispose() {
    _disposeWhenIdle = false;
    _engineEpoch++;
    _suspended = false;
    _idleTimer?.cancel();
    _idleTimer = null;
    final task = _active;
    if (task != null) {
      task.done = true;
      task.cancelTimers();
      if (!task.completer.isCompleted) {
        task.completer.completeError(const AnimeStreamException('动态嗅探已关闭'));
      }
    }
    _active = null;
    unawaited(_nativeSub?.cancel());
    unawaited(_jsSub?.cancel());
    _nativeSub = null;
    _jsSub = null;
    final controller = _controller;
    _controller = null;
    _nativeMonitorEnabled = false;
    _resetFuture = null;
    if (controller != null) {
      unawaited(controller.dispose());
    }
  }

  String _canonicalHeader(String lower) => switch (lower) {
    'referer' => 'Referer',
    'origin' => 'Origin',
    'user-agent' => 'User-Agent',
    'cookie' => 'Cookie',
    _ => lower,
  };

  String? _headerValue(Map<String, String> headers, String name) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower && entry.value.trim().isNotEmpty) {
        return entry.value.trim();
      }
    }
    return null;
  }
}

/// Tries static HTTP resolution first, then the hidden-WebView fallback only
/// when the HTTP resolver marked the page as requiring dynamic sniffing and the
/// user enabled the experimental setting.
class TieredStreamResolver implements VideoStreamResolver {
  TieredStreamResolver({
    required this.http,
    required this.sniff,
    required this.sniffEnabled,
  });

  final VideoStreamResolver http;
  final VideoStreamResolver sniff;
  final bool sniffEnabled;

  static const _staticTimeout = Duration(milliseconds: 3500);

  void blockUrl(String url) {
    final target = sniff;
    if (target is WebViewSniffResolver) target.blockUrl(url);
  }

  @override
  Future<AnimeResolvedStream> resolve(
    String episodePageUrl,
    AnimeSource source, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const AnimeStreamException('请求已取消');
    }
    if (sniffEnabled &&
        source.stream.strategy == 'webview_sniff' &&
        !isDirectMediaUrl(episodePageUrl)) {
      return _sniff(
        episodePageUrl,
        source,
        cancelToken,
        staticMessage: '',
      );
    }
    final httpCancel = CancelToken();
    cancelToken?.whenCancel.then((_) {
      if (!httpCancel.isCancelled) httpCancel.cancel('cancelled');
    });
    try {
      return await http
          .resolve(episodePageUrl, source, cancelToken: httpCancel)
          .timeout(_staticTimeout);
    } on TimeoutException {
      if (!httpCancel.isCancelled) httpCancel.cancel('static_timeout');
      if (cancelToken?.isCancelled ?? false) {
        throw const AnimeStreamException('请求已取消');
      }
      if (!sniffEnabled) {
        throw const AnimeStreamException(
          '静态解析超时（3.5 秒），当前未开启动态嗅探',
          requiresDynamicSniff: true,
          sniffSettingRequired: true,
        );
      }
      return _sniff(
        episodePageUrl,
        source,
        cancelToken,
        staticMessage: '静态解析超时（3.5 秒）',
      );
    } on AnimeStreamException catch (error) {
      if (cancelToken?.isCancelled ?? false) {
        throw const AnimeStreamException('请求已取消');
      }
      if (!error.requiresDynamicSniff) rethrow;
      if (!sniffEnabled) {
        throw AnimeStreamException(
          '${error.message}（当前未开启动态嗅探，请在设置 → 看番中开启）',
          requiresDynamicSniff: true,
          sniffSettingRequired: true,
        );
      }
      return _sniff(
        episodePageUrl,
        source,
        cancelToken,
        staticMessage: error.message,
      );
    }
  }

  Future<AnimeResolvedStream> _sniff(
    String episodePageUrl,
    AnimeSource source,
    CancelToken? cancelToken, {
    required String staticMessage,
  }) async {
    try {
      return await sniff.resolve(
        episodePageUrl,
        source,
        cancelToken: cancelToken,
      );
    } on AnimeStreamException catch (sniffError) {
      final prefix = staticMessage.isEmpty ? '' : '$staticMessage；';
      throw AnimeStreamException(
        '$prefix动态嗅探：${sniffError.message}',
        requiresDynamicSniff: true,
      );
    }
  }
}

const _iframeScript = r'''
(() => {
  try {
    return Array.from(document.querySelectorAll('iframe'))
      .map(function (f) {
        const src = f.src || f.getAttribute('src') || '';
        const rect = f.getBoundingClientRect
          ? f.getBoundingClientRect()
          : { width: 0, height: 0 };
        return { src: src, area: (rect.width || 0) * (rect.height || 0) };
      })
      .filter(function (item) { return item.src; })
      .sort(function (a, b) {
        const score = function (s) {
          const v = s.toLowerCase();
          let n = 0;
          if (/(player|play|jx|m3u8|dp|art)/.test(v)) n += 1000;
          if (/(ads?|login|passport|download)/.test(v)) n -= 2000;
          return n;
        };
        return (score(b.src) - score(a.src)) || (b.area - a.area);
      })
      .map(function (item) { return item.src; });
  } catch (e) {
    return [];
  }
})()
''';

const _nudgeScript = r'''
(() => {
  try {
    // AGE-style sites put the real player behind a Bootstrap source tab. Pick
    // a clearly free/m3u8 tab before clicking the play overlay. Never click a
    // VIP/login tab and never navigate away.
    const tabs = document.querySelectorAll(
      '[data-bs-toggle="pill"][data-bs-target*="playlist-source"]'
    );
    for (const tab of tabs) {
      const target = (tab.getAttribute('data-bs-target') || '').toLowerCase();
      if (/(vip|qiyi|login|passport)/.test(target)) continue;
      if (/(m3u8|ff|bfzy|wj|free)/.test(target)) {
        try { tab.click(); break; } catch (e) {}
      }
    }
    const nodes = document.querySelectorAll(
      'button, [role="button"], .vjs-big-play-button, .dplayer-play-icon, ' +
      '.artplayer-icon-play, .art-state, .xgplayer-start, .play-btn, ' +
      '[class*="play-icon"], [class*="play-button"]'
    );
    for (const el of nodes) {
      const label = (
        (el.getAttribute('aria-label') || '') + ' ' +
        (el.title || '') + ' ' +
        (el.textContent || '')
      ).toLowerCase();
      if (/(download|下载|login|登录|next|下一)/.test(label)) continue;
      const explicit = el.matches(
        '.vjs-big-play-button, .dplayer-play-icon, .artplayer-icon-play, ' +
        '.art-state, .xgplayer-start, .play-btn'
      );
      if (explicit || /(play|播放|开始|立即观看)/.test(label)) {
        try { el.click(); return 'clicked'; } catch (e) {}
      }
    }
    const video = document.querySelector('video');
    if (video) {
      try {
        video.muted = true;
        const r = video.getBoundingClientRect();
        const x = r.left + r.width / 2;
        const y = r.top + r.height / 2;
        video.dispatchEvent(new MouseEvent('click', {
          bubbles: true, clientX: x, clientY: y
        }));
        return 'video-clicked';
      } catch (e) {}
    }
  } catch (e) {}
  return 'none';
})()
''';

const _captureTemplate = r'''
(() => {
  const token = __SNIFF_TOKEN__;
  const sent = new Set();
  const send = (raw, via) => {
    try {
      if (typeof raw !== 'string' || raw.length === 0) return;
      let url;
      try { url = new URL(raw, location.href).href; } catch (e) { return; }
      if (!/^https?:/i.test(url)) return;
      const fromMediaElement = via === 'dom' || via === 'media-src';
      const hint = /(m3u8|mp4|flv|hls|playlist|manifest|video|\/stream)/i.test(url);
      if (!fromMediaElement && !hint) return;
      if (sent.has(url) || sent.size > 300) return;
      sent.add(url);
      if (window.chrome && window.chrome.webview) {
        window.chrome.webview.postMessage(JSON.stringify({
          token: token, url: url, via: via, frame: location.href
        }));
      }
    } catch (e) {}
  };

  try {
    Object.defineProperty(navigator, 'webdriver', {
      configurable: true,
      get: () => undefined
    });
  } catch (e) {}

  const mute = (el) => {
    try { el.muted = true; el.volume = 0; } catch (e) {}
  };
  const muteAll = () => {
    try { document.querySelectorAll('video, audio').forEach(mute); } catch (e) {}
  };
  const mediaProto =
    typeof HTMLMediaElement !== 'undefined' ? HTMLMediaElement.prototype : null;
  const origPlay = mediaProto && mediaProto.play;
  if (origPlay) {
    mediaProto.play = function () {
      mute(this);
      return origPlay.apply(this, arguments);
    };
  }
  try {
    new MutationObserver(muteAll).observe(document.documentElement, {
      childList: true, subtree: true
    });
  } catch (e) {}
  document.addEventListener('play', (event) => mute(event.target), true);
  document.addEventListener('DOMContentLoaded', muteAll, { once: true });
  muteAll();

  if (window.__ppSnifferInstalled) return;
  window.__ppSnifferInstalled = true;
  const origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function () {
      try {
        const input = arguments[0];
        const value = input && typeof input === 'object' ? input.url : input;
        send(value, 'fetch');
      } catch (e) {}
      return origFetch.apply(this, arguments);
    };
  }
  const origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    try { send(url, 'xhr'); } catch (e) {}
    return origOpen.apply(this, arguments);
  };
  const scan = () => {
    try {
      performance.getEntriesByType('resource').forEach((entry) => {
        send(entry.name, 'performance');
      });
    } catch (e) {}
    try {
      document.querySelectorAll('video, source').forEach((el) => {
        send(el.currentSrc || el.src || '', 'dom');
      });
    } catch (e) {}
  };
  try {
    const desc = Object.getOwnPropertyDescriptor(
      HTMLMediaElement.prototype, 'src'
    );
    if (desc && desc.set) {
      Object.defineProperty(HTMLMediaElement.prototype, 'src', {
        configurable: true,
        enumerable: desc.enumerable,
        get: desc.get,
        set: function (value) {
          try { send(value, 'media-src'); } catch (e) {}
          return desc.set.call(this, value);
        }
      });
    }
  } catch (e) {}
  document.addEventListener('DOMContentLoaded', scan, { once: true });
  try {
    new MutationObserver(scan).observe(document.documentElement, {
      childList: true, subtree: true, attributes: true, attributeFilter: ['src']
    });
  } catch (e) {}
  try { setInterval(scan, 300); } catch (e) {}
  scan();
})();
''';

String get _captureScript =>
    _captureTemplate.replaceFirst('__SNIFF_TOKEN__', jsonEncode(_sniffToken));
