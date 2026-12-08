import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';
import 'anime_http_client.dart';
import 'stream_resolver.dart';

/// Tier 1 resolver: direct-link short-circuit plus pure HTTP extraction.
///
/// Strategy order for episode pages:
/// 1. Inline player JSON (`player_aaaa` etc.) with optional URL decoding.
/// 2. Media URL regex over HTML and scripts.
/// 3. Up to two levels of `iframe` / `frame` / `embed` following.
class HttpStreamResolver implements VideoStreamResolver {
  HttpStreamResolver(this.client);

  final AnimeHttpClient client;

  static const _maxIframes = 5;
  static const _maxIframeDepth = 2;

  @override
  Future<AnimeResolvedStream> resolve(
    String episodePageUrl,
    AnimeSource source, {
    CancelToken? cancelToken,
  }) async {
    if (isDirectMediaUrl(episodePageUrl)) {
      return _streamFromUrl(
        episodePageUrl,
        source,
        referer: source.baseUrl.trim(),
      );
    }
    try {
      return await _resolvePage(
        source,
        episodePageUrl,
        depth: 0,
        visited: <String>{},
        pageReferer: episodePageUrl,
        cancelToken: cancelToken,
      );
    } on AnimeStreamException {
      rethrow;
    } on AnimeHttpException catch (error) {
      debugPrint(
        '[anime-resolve] page failed source=${source.name} '
        'url=$episodePageUrl status=${error.statusCode} '
        'message=${error.message}',
      );
      throw AnimeStreamException(error.message);
    } catch (error) {
      debugPrint(
        '[anime-resolve] page failed source=${source.name} '
        'url=$episodePageUrl error=${error.runtimeType}: $error',
      );
      throw AnimeStreamException('${source.name}：$error');
    }
  }

  Future<AnimeResolvedStream> _resolvePage(
    AnimeSource source,
    String url, {
    required int depth,
    required Set<String> visited,
    required String pageReferer,
    CancelToken? cancelToken,
  }) async {
    if (!visited.add(url)) {
      throw const AnimeStreamException('播放页出现循环引用');
    }
    final response = await client.get(
      url,
      headers: _headers(source, referer: pageReferer),
      cancelToken: cancelToken,
      timeout: const Duration(seconds: 8),
      retries: 1,
      verifySsl: source.verifySsl,
    );
    final direct =
        _extractPlayerStream(
          response.text,
          response.uri,
          source,
          pageReferer,
        ) ??
        _extractStream(response.text, response.uri, source, pageReferer);
    if (direct != null) return direct;
    if (depth >= _maxIframeDepth) {
      throw const AnimeStreamException(
        '未找到直链，可能需要动态嗅探',
        requiresDynamicSniff: true,
      );
    }
    final iframes = _extractIframes(response.text, response.uri);
    AnimeStreamException? lastError;
    var sniffSeen = false;
    for (final iframe in iframes.take(_maxIframes)) {
      try {
        return await _resolvePage(
          source,
          iframe,
          depth: depth + 1,
          visited: visited,
          pageReferer: pageReferer,
          cancelToken: cancelToken,
        );
      } on AnimeStreamException catch (error) {
        if (cancelToken?.isCancelled ?? false) {
          throw const AnimeStreamException('请求已取消');
        }
        lastError = error;
        sniffSeen = sniffSeen || error.requiresDynamicSniff;
        debugPrint(
          '[anime-resolve] iframe failed source=${source.name} '
          'page=$pageReferer iframe=$iframe message=${error.message} '
          'requiresSniff=${error.requiresDynamicSniff}',
        );
        if (error.sniffSettingRequired) rethrow;
      } on AnimeHttpException catch (error) {
        if (cancelToken?.isCancelled ?? false) {
          throw const AnimeStreamException('请求已取消');
        }
        lastError = AnimeStreamException(error.message);
        debugPrint(
          '[anime-resolve] iframe failed source=${source.name} '
          'page=$pageReferer iframe=$iframe status=${error.statusCode} '
          'message=${error.message}',
        );
      }
    }
    if (sniffSeen) {
      throw AnimeStreamException(
        lastError?.message ?? '未找到直链，可能需要动态嗅探',
        requiresDynamicSniff: true,
        sniffSettingRequired: lastError?.sniffSettingRequired ?? false,
      );
    }
    if (lastError != null) {
      throw AnimeStreamException(
        '${source.name}：内嵌播放器请求失败：${lastError.message}',
      );
    }
    throw const AnimeStreamException(
      '未找到直链，可能需要动态嗅探',
      requiresDynamicSniff: true,
    );
  }

  AnimeResolvedStream? _extractPlayerStream(
    String html,
    Uri baseUri,
    AnimeSource source,
    String referer,
  ) {
    final marker = RegExp(r'player_[A-Za-z0-9_]+\s*=\s*');
    for (final match in marker.allMatches(html)) {
      final start = html.indexOf('{', match.end);
      if (start < 0) continue;
      final end = _findObjectEnd(html, start);
      if (end < 0) continue;
      try {
        final data = jsonDecode(html.substring(start, end + 1));
        if (data is! Map) continue;
        var url = data['url']?.toString() ?? '';
        if (url.isEmpty) continue;
        final encrypt = _asInt(data['encrypt']);
        url = _decryptUrl(url, encrypt);
        final resolved = resolveHttpUrl(baseUri, _unescape(url));
        if (resolved == null) continue;
        return _streamFromUrl(resolved, source, referer: referer);
      } catch (_) {
        // Try the next inline player object.
      }
    }
    return null;
  }

  int _findObjectEnd(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var index = start; index < text.length; index++) {
      final char = text[index];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == '\\') {
          escaped = true;
        } else if (char == '"') {
          inString = false;
        }
        continue;
      }
      if (char == '"') {
        inString = true;
      } else if (char == '{') {
        depth++;
      } else if (char == '}') {
        depth--;
        if (depth == 0) return index;
      }
    }
    return -1;
  }

  String _decryptUrl(String value, int encrypt) {
    var result = value;
    if (encrypt == 1) {
      result = Uri.decodeComponent(result);
    } else if (encrypt == 2) {
      try {
        var encoded = result.replaceAll('-', '+').replaceAll('_', '/');
        encoded = encoded.padRight((encoded.length + 3) ~/ 4 * 4, '=');
        result = utf8.decode(base64Decode(encoded));
      } catch (_) {
        // Keep the original value; the direct-link regex may still find it.
      }
      result = Uri.decodeComponent(result);
    }
    return _unescape(result);
  }

  AnimeResolvedStream? _extractStream(
    String html,
    Uri baseUri,
    AnimeSource source,
    String referer,
  ) {
    final unescaped = _unescape(html);
    final candidates = <String>[];
    for (final match in RegExp(
      r'''(?:https?:)?//[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?''',
      caseSensitive: false,
    ).allMatches(unescaped)) {
      candidates.add(match.group(0)!);
    }
    for (final match in RegExp(
      r'''["']([^"']+\.(?:m3u8|mp4)[^"']*)["']''',
      caseSensitive: false,
    ).allMatches(unescaped)) {
      candidates.add(match.group(1)!);
    }
    // A page often contains an ad/poster video before the real player (AGE
    // serves `/Play/adposter.mp4`). Prefer HLS and skip obvious ad tokens
    // instead of handing the first media URL to mpv.
    candidates.sort((a, b) {
      final ah = a.toLowerCase().contains('.m3u8');
      final bh = b.toLowerCase().contains('.m3u8');
      if (ah == bh) return 0;
      return ah ? -1 : 1;
    });
    for (final candidate in candidates) {
      final resolved = resolveHttpUrl(baseUri, candidate);
      if (resolved == null || _isLikelyAdMedia(resolved)) continue;
      return _streamFromUrl(resolved, source, referer: referer);
    }
    return null;
  }

  static final _adMediaToken = RegExp(
    r'(?:^|[/_.?&=-])(?:adposter|ad|ads|adv|advert|advertisement|'
    r'preroll|midroll|guanggao|gg|sponsor)(?:[/_.?&=-]|$)',
    caseSensitive: false,
  );

  static bool _isLikelyAdMedia(String value) {
    final path = Uri.tryParse(value)?.path ?? value;
    return _adMediaToken.hasMatch(path);
  }

  List<String> _extractIframes(String html, Uri baseUri) {
    final result = <String>[];
    for (final match in RegExp(
      r'''<(?:iframe|frame|embed)[^>]+src\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).allMatches(html)) {
      final resolved = resolveHttpUrl(baseUri, match.group(1)!);
      if (resolved != null && !_isLikelyAdMedia(resolved)) {
        result.add(resolved);
      }
    }
    return result;
  }

  AnimeResolvedStream _streamFromUrl(
    String url,
    AnimeSource source, {
    String referer = '',
  }) {
    // CDNs such as the MX/YZYY hosts reject the playlist without the episode
    // page Referer. The source headers win when they already define one.
    final headers = Map<String, String>.from(source.headers);
    final hasReferer = headers.keys.any(
      (key) => key.toLowerCase() == 'referer',
    );
    if (!hasReferer && referer.trim().isNotEmpty) {
      headers['Referer'] = referer.trim();
    }
    debugPrint(
      '[anime-resolve] source=${source.name} stream=$url '
      'kind=${streamKindForUrl(url).name} '
      'referer=${headers['Referer'] ?? '-'}',
    );
    return AnimeResolvedStream(
      url: url,
      kind: streamKindForUrl(url),
      headers: headers,
      verifySsl: source.verifySsl,
    );
  }

  Map<String, String> _headers(AnimeSource source, {required String referer}) {
    final headers = Map<String, String>.from(source.headers);
    final hasReferer = headers.keys.any(
      (key) => key.toLowerCase() == 'referer',
    );
    if (!hasReferer && referer.isNotEmpty) headers['Referer'] = referer;
    return headers;
  }

  String _unescape(String value) {
    var result = value
        .replaceAll(r'\/', '/')
        .replaceAll(RegExp(r'\\u002[fF]'), '/')
        .replaceAll('&amp;', '&');
    result = result.replaceAllMapped(
      RegExp(r'%u([0-9a-fA-F]{4})'),
      (match) => String.fromCharCode(int.parse(match.group(1)!, radix: 16)),
    );
    return result;
  }

  int _asInt(Object? value) => switch (value) {
    int v => v,
    num v => v.toInt(),
    String v => int.tryParse(v) ?? 0,
    _ => 0,
  };
}
