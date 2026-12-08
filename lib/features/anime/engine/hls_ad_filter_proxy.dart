// The proxy keeps its prefetch fields private while exposing readable named
// constructor arguments, which the analyzer would otherwise suggest replacing
// with private initializing formals.
// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import '../models/anime_stream_models.dart';
import 'anime_http_client.dart';

/// Result of preparing a stream for playback.
class AnimeAdFilterResult {
  const AnimeAdFilterResult({
    required this.url,
    this.skipped = Duration.zero,
    this.knownDuration = Duration.zero,
    this.proxy,
  });

  final String url;
  final Duration skipped;

  /// Exact VOD duration summed from the delivered `#EXTINF` values.
  final Duration knownDuration;

  /// Non-null when a local playlist proxy is serving the stream. The caller
  /// owns it and must [HlsAdFilterProxy.dispose] it when playback ends.
  final HlsAdFilterProxy? proxy;

  bool get proxied => proxy != null;
}

/// Pure result of filtering a media playlist.
class AnimePlaylistFilterResult {
  const AnimePlaylistFilterResult({
    required this.text,
    required this.modified,
    required this.skipped,
    this.knownDuration = Duration.zero,
  });

  final String text;
  final bool modified;
  final Duration skipped;

  /// Sum of the positive `#EXTINF` values in the delivered playlist.
  final Duration knownDuration;
}

class AnimeMasterPlaylistResult {
  const AnimeMasterPlaylistResult({required this.text, required this.variants});

  final String text;
  final List<Uri> variants;
}

/// One `#EXT-X-STREAM-INF` variant with its declared bandwidth.
class AnimeMasterVariantInfo {
  const AnimeMasterVariantInfo({
    required this.uri,
    required this.bandwidth,
    required this.index,
  });

  final Uri uri;
  final int bandwidth;
  final int index;
}

/// In-memory snapshot of a playlist fetched by the next-episode prefetcher.
///
/// It never contains media segments; at most one master playlist or one media
/// playlist plus the selected variant's playlist text.
class AnimePlaylistSnapshot {
  const AnimePlaylistSnapshot({
    required this.streamUrl,
    required this.createdAt,
    this.masterText,
    this.masterBase,
    this.variants = const [],
    this.prefetchedVariantIndex,
    this.prefetchedVariantText,
    this.prefetchedVariantBase,
    this.mediaText,
    this.mediaBase,
  });

  final String streamUrl;
  final DateTime createdAt;
  final String? masterText;
  final Uri? masterBase;
  final List<Uri> variants;
  final int? prefetchedVariantIndex;
  final String? prefetchedVariantText;
  final Uri? prefetchedVariantBase;
  final String? mediaText;
  final Uri? mediaBase;

  bool get isMaster => masterText != null;

  int get byteLength =>
      (masterText?.length ?? 0) +
      (prefetchedVariantText?.length ?? 0) +
      (mediaText?.length ?? 0);
}

class _Segment {
  _Segment({required this.uri, required this.tags, required this.duration});

  final String uri;
  final List<String> tags;
  final Duration duration;
}

bool looksLikeMasterPlaylist(String text) =>
    RegExp(r'^#EXT-X-STREAM-INF', multiLine: true).hasMatch(text);

/// Ad-like token in a segment URL. Real content playlists also use
/// discontinuity markers every few segments, so "short block" alone must never
/// be treated as an ad.
final _adToken = RegExp(
  r'(?:^|[/_.?&=-])(?:ad|ads|adv|advert|advertisement|guanggao|gg|sponsor|preroll|midroll)(?:[/_.?&=-]|$)',
);

double? _extinfSeconds(String tag) {
  if (!tag.startsWith('#EXTINF:')) return null;
  final value = tag.substring(8).split(',').first.trim();
  return double.tryParse(value);
}

Duration _sumExtinf(Iterable<String> lines) {
  var milliseconds = 0;
  for (final line in lines) {
    final seconds = _extinfSeconds(line.trim());
    if (seconds != null && seconds.isFinite && seconds > 0) {
      milliseconds += (seconds * 1000).round();
    }
  }
  return Duration(milliseconds: milliseconds);
}

Uri? _resolveUri(Uri base, String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final parsed = Uri.tryParse(value);
  if (parsed == null) return null;
  if (parsed.scheme.isNotEmpty) {
    return parsed.scheme == 'http' || parsed.scheme == 'https' ? parsed : null;
  }
  final resolved = base.resolveUri(parsed);
  return resolved.scheme == 'http' || resolved.scheme == 'https'
      ? resolved
      : null;
}

/// Removes short, middle, discontinuity-delimited blocks from a VOD media
/// playlist. Only the observed ad pattern is targeted: a block sandwiched
/// between content blocks, lasting at most [maxAdBlock] and made of at most
/// [maxAdSegments] segments.
///
/// The function is intentionally conservative:
/// - encrypted / fMP4 playlists (`EXT-X-KEY`, `EXT-X-MAP`) are never touched;
/// - live/event playlists and playlists with `EXT-X-DISCONTINUITY-SEQUENCE`
///   are never touched;
/// - the first and last blocks are always kept;
/// - any parse irregularity returns the original text.
AnimePlaylistFilterResult filterMediaPlaylist(
  String text,
  Uri baseUri, {
  Duration maxAdBlock = const Duration(seconds: 30),
  int maxAdSegments = 8,
  bool removeAds = true,
  bool assumeVod = false,
}) {
  final lines = const LineSplitter().convert(text);
  final firstLine = lines
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  if (!firstLine.startsWith('#EXTM3U')) {
    return AnimePlaylistFilterResult(
      text: text,
      modified: false,
      skipped: Duration.zero,
      knownDuration: Duration.zero,
    );
  }
  final totalDuration = _sumExtinf(lines);
  var isVod = false;
  var hasEndList = false;
  var hasPlaylistType = false;
  var isEvent = false;
  var protected = false;
  for (final line in lines) {
    final value = line.trim();
    if (value.startsWith('#EXT-X-KEY') ||
        value.startsWith('#EXT-X-MAP') ||
        value.startsWith('#EXT-X-DISCONTINUITY-SEQUENCE')) {
      protected = true;
    }
    if (value == '#EXT-X-ENDLIST') hasEndList = true;
    if (value.startsWith('#EXT-X-PLAYLIST-TYPE:')) {
      hasPlaylistType = true;
      final type = value.substring(21).trim().toUpperCase();
      if (type == 'VOD') isVod = true;
      if (type == 'EVENT') isEvent = true;
    }
  }
  // The caller is an anime episode (VOD). `assumeVod` lets us complete the
  // finite-playlist tags even when the source omitted both hints.
  final treatAsVod = !isEvent && (isVod || hasEndList || assumeVod);
  if (!treatAsVod || protected) {
    return AnimePlaylistFilterResult(
      text: text,
      modified: false,
      skipped: Duration.zero,
      knownDuration: totalDuration,
    );
  }
  final needsHeaders = !hasPlaylistType;
  final needsEndList = !hasEndList;

  final header = <String>[];
  final footer = <String>[];
  final blocks = <List<_Segment>>[];
  var current = <_Segment>[];
  var pendingTags = <String>[];
  var sawMedia = false;

  for (final line in lines) {
    final value = line.trim();
    if (value.isEmpty) continue;
    if (value.startsWith('#')) {
      if (value == '#EXT-X-DISCONTINUITY') {
        if (sawMedia) {
          blocks.add(current);
          current = <_Segment>[];
        }
        continue;
      }
      if (!sawMedia && !value.startsWith('#EXTINF:')) {
        header.add(value);
      } else {
        pendingTags.add(value);
      }
      continue;
    }

    // URI line.
    final tagList = List<String>.unmodifiable(pendingTags);
    pendingTags = <String>[];
    var duration = Duration.zero;
    for (final tag in tagList) {
      final seconds = _extinfSeconds(tag);
      if (seconds != null) {
        duration = Duration(milliseconds: (seconds * 1000).round());
        break;
      }
    }
    current.add(_Segment(uri: value, tags: tagList, duration: duration));
    sawMedia = true;
  }

  if (sawMedia) {
    blocks.add(current);
    footer.addAll(pendingTags);
  }
  final mediaBlocks = [
    for (final block in blocks)
      if (block.isNotEmpty) block,
  ];
  if (mediaBlocks.isEmpty) {
    return AnimePlaylistFilterResult(
      text: text,
      modified: false,
      skipped: Duration.zero,
      knownDuration: totalDuration,
    );
  }

  final removed = <int>{};
  var skipped = Duration.zero;
  if (removeAds && mediaBlocks.length >= 3) {
    for (var index = 1; index < mediaBlocks.length - 1; index++) {
      final block = mediaBlocks[index];
      var total = Duration.zero;
      for (final segment in block) {
        total += segment.duration;
      }
      if (total > maxAdBlock || block.length > maxAdSegments) continue;
      final hasAdUri = block.any(
        (segment) => _adToken.hasMatch(segment.uri.toLowerCase()),
      );
      // Keep the original content-ad-content pattern for sources whose ad
      // segments have opaque filenames, but only when the playlist really is
      // just those three blocks. Multi-block playlists are never guessed.
      final contentAdContentShape = mediaBlocks.length == 3;
      if (!hasAdUri && !contentAdContentShape) continue;
      removed.add(index);
      skipped += total;
    }
  }
  if (removed.isEmpty && !needsHeaders && !needsEndList) {
    return AnimePlaylistFilterResult(
      text: text,
      modified: false,
      skipped: Duration.zero,
      knownDuration: totalDuration,
    );
  }

  final buffer = StringBuffer();
  for (final line in header) {
    buffer.writeln(line);
  }
  if (needsHeaders) buffer.writeln('#EXT-X-PLAYLIST-TYPE:VOD');
  var writtenBlocks = 0;
  for (var index = 0; index < mediaBlocks.length; index++) {
    if (removed.contains(index)) continue;
    if (writtenBlocks > 0) buffer.writeln('#EXT-X-DISCONTINUITY');
    for (final segment in mediaBlocks[index]) {
      for (final tag in segment.tags) {
        buffer.writeln(tag);
      }
      final resolved = _resolveUri(baseUri, segment.uri);
      buffer.writeln(resolved?.toString() ?? segment.uri);
    }
    writtenBlocks++;
  }
  for (final line in footer) {
    buffer.writeln(line);
  }
  if (needsEndList) buffer.writeln('#EXT-X-ENDLIST');

  final knownMilliseconds =
      totalDuration.inMilliseconds - skipped.inMilliseconds;
  final knownDuration = Duration(
    milliseconds: knownMilliseconds < 0 ? 0 : knownMilliseconds,
  );
  debugPrint(
    '[anime] ad filter removed ${removed.length} block(s), '
    '${skipped.inMilliseconds}ms; known=${knownDuration.inMilliseconds}ms',
  );
  return AnimePlaylistFilterResult(
    text: buffer.toString(),
    modified: true,
    skipped: skipped,
    knownDuration: knownDuration,
  );
}

/// Rewrites a master playlist so variant URLs point at [localUrlFor] while
/// other URI attributes stay absolute against [baseUri].
AnimeMasterPlaylistResult rewriteMasterPlaylist(
  String text,
  Uri baseUri,
  String Function(int index) localUrlFor,
) {
  final lines = const LineSplitter().convert(text);
  final variants = <Uri>[];
  final buffer = StringBuffer();
  var expectVariant = false;
  for (final line in lines) {
    final value = line.trim();
    if (value.isEmpty) continue;
    if (value.startsWith('#EXT-X-STREAM-INF')) {
      buffer.writeln(value);
      expectVariant = true;
      continue;
    }
    if (value.startsWith('#')) {
      buffer.writeln(_rewriteUriAttributes(value, baseUri));
      continue;
    }
    if (expectVariant) {
      final resolved = _resolveUri(baseUri, value);
      if (resolved == null) {
        buffer.writeln(value);
      } else {
        final index = variants.length;
        variants.add(resolved);
        buffer.writeln(localUrlFor(index));
      }
      expectVariant = false;
      continue;
    }
    final resolved = _resolveUri(baseUri, value);
    buffer.writeln(resolved?.toString() ?? value);
  }
  return AnimeMasterPlaylistResult(text: buffer.toString(), variants: variants);
}

/// Absolute variant URLs of a master playlist, in declaration order.
List<Uri> parseMasterVariants(String text, Uri baseUri) => [
  for (final variant in parseMasterVariantInfos(text, baseUri)) variant.uri,
];

/// Parses master variants together with their declared `BANDWIDTH`.
///
/// mpv's `hls-bitrate=max` selects the highest-bandwidth variant, so the
/// prefetcher and the ad-filter probe should follow the same rule instead of
/// always probing the first line.
List<AnimeMasterVariantInfo> parseMasterVariantInfos(String text, Uri baseUri) {
  final variants = <AnimeMasterVariantInfo>[];
  var expectVariant = false;
  var bandwidth = 0;
  for (final line in const LineSplitter().convert(text)) {
    final value = line.trim();
    if (value.isEmpty) continue;
    if (value.startsWith('#EXT-X-STREAM-INF')) {
      expectVariant = true;
      final match = RegExp(r'BANDWIDTH=(\d+)').firstMatch(value);
      bandwidth = int.tryParse(match?.group(1) ?? '') ?? 0;
      continue;
    }
    if (value.startsWith('#')) continue;
    if (!expectVariant) continue;
    final resolved = _resolveUri(baseUri, value);
    if (resolved != null) {
      variants.add(
        AnimeMasterVariantInfo(
          uri: resolved,
          bandwidth: bandwidth,
          index: variants.length,
        ),
      );
    }
    expectVariant = false;
    bandwidth = 0;
  }
  return variants;
}

/// True when [text] is a finite VOD media playlist. Live/event playlists are
/// never proxied because a locally served snapshot would go stale.
bool isVodMediaPlaylist(String text) {
  final lines = const LineSplitter().convert(text);
  var sawHeader = false;
  var isVod = false;
  var isEvent = false;
  var hasEndList = false;
  for (final line in lines) {
    final value = line.trim();
    if (value.isEmpty) continue;
    if (!sawHeader) {
      if (!value.startsWith('#EXTM3U')) return false;
      sawHeader = true;
      continue;
    }
    if (value == '#EXT-X-ENDLIST') hasEndList = true;
    if (value.startsWith('#EXT-X-PLAYLIST-TYPE:')) {
      final type = value.substring(21).trim().toUpperCase();
      if (type == 'VOD') isVod = true;
      if (type == 'EVENT') isEvent = true;
    }
  }
  return sawHeader && !isEvent && (isVod || hasEndList);
}

/// Resolves every media URI and `URI="..."` attribute to an absolute URL.
///
/// The playlist proxy is served from `127.0.0.1`, so relative segment/key/
/// init-section paths must be made absolute against the original CDN playlist
/// before they are delivered to mpv.
String rewriteMediaPlaylistUris(String text, Uri baseUri) {
  final buffer = StringBuffer();
  for (final line in const LineSplitter().convert(text)) {
    final value = line.trim();
    if (value.isEmpty) continue;
    if (value.startsWith('#')) {
      buffer.writeln(_rewriteUriAttributes(value, baseUri));
      continue;
    }
    final resolved = _resolveUri(baseUri, value);
    buffer.writeln(resolved?.toString() ?? value);
  }
  return buffer.toString();
}

final _uriAttribute = RegExp(r'''URI="([^"]*)"''');

String _rewriteUriAttributes(String tag, Uri baseUri) {
  if (!tag.contains('URI=')) return tag;
  return tag.replaceAllMapped(_uriAttribute, (match) {
    final resolved = _resolveUri(baseUri, match.group(1) ?? '');
    return resolved == null ? match.group(0)! : 'URI="${resolved.toString()}"';
  });
}

/// A local HTTP server that serves an HLS playlist while segments keep loading
/// directly from the original CDN.
///
/// The server is loopback-only and uses a random path token. It never proxies
/// media segments (batch A): it adds one playlist request per stream and no
/// bandwidth cost, but lets the next-episode prefetcher hand mpv a validated,
/// already-fetched playlist. Any failure falls back to the original URL in
/// [prepare].
class HlsAdFilterProxy {
  HlsAdFilterProxy._(
    this._server,
    this._token,
    this._client,
    this._headers,
    this._masterText,
    this._masterBase,
    List<Uri> variants,
    this._mediaText, {
    required this.skipped,
    required this._removeAds,
    required bool verifySsl,
    int? prefetchedVariantIndex,
    String? prefetchedVariantText,
    Uri? prefetchedVariantBase,
  }) : _variants = List<Uri>.of(variants),
       _verifySsl = verifySsl,
       _prefetchedVariantIndex = prefetchedVariantIndex,
       _prefetchedVariantText = prefetchedVariantText,
       _prefetchedVariantBase = prefetchedVariantBase;

  final HttpServer _server;
  final String _token;
  final AnimeHttpClient _client;
  final Map<String, String> _headers;
  final String? _masterText;
  final Uri? _masterBase;
  final List<Uri> _variants;
  final String? _mediaText;
  final Duration skipped;
  final bool _removeAds;
  final bool _verifySsl;
  final int? _prefetchedVariantIndex;
  final String? _prefetchedVariantText;
  final Uri? _prefetchedVariantBase;
  final Map<int, String> _variantCache = {};
  bool _closed = false;

  Uri get url => Uri.parse(
    _masterText != null
        ? 'http://127.0.0.1:${_server.port}/$_token/master.m3u8'
        : 'http://127.0.0.1:${_server.port}/$_token/media.m3u8',
  );

  static Future<AnimeAdFilterResult> prepare({
    required AnimeResolvedStream stream,
    required AnimeHttpClient client,
    required bool enabled,
    AnimePlaylistSnapshot? snapshot,
    bool verifySsl = true,
    CancelToken? cancelToken,
  }) async {
    final original = AnimeAdFilterResult(url: stream.url);
    if (stream.kind != AnimeStreamKind.hls) return original;
    if (cancelToken?.isCancelled ?? false) return original;
    try {
      final snap = snapshot?.streamUrl == stream.url ? snapshot : null;
      final AnimeHttpResponse response;
      if (snap != null && (snap.masterText != null || snap.mediaText != null)) {
        final text = snap.masterText ?? snap.mediaText!;
        final base = snap.masterBase ?? snap.mediaBase ?? Uri.parse(stream.url);
        response = AnimeHttpResponse(text: text, uri: base, headers: const {});
      } else {
        response = await client.get(
          stream.url,
          headers: stream.headers,
          cancelToken: cancelToken,
          timeout: const Duration(seconds: 8),
          retries: 1,
          verifySsl: verifySsl,
        );
      }
      if (!response.text.contains('#EXTM3U')) return original;
      final base = response.uri;
      if (looksLikeMasterPlaylist(response.text)) {
        final infos = parseMasterVariantInfos(response.text, base);
        if (infos.isEmpty) return original;
        final variants = [for (final info in infos) info.uri];
        final preferred = _preferredVariantIndex(
          infos,
          snap?.prefetchedVariantIndex,
        );
        // Probe the variant mpv would pick (`hls-bitrate=max`) first, then
        // fall back to the remaining variants.
        final order = <int>[
          preferred,
          for (var index = 0; index < infos.length; index++)
            if (index != preferred) index,
        ];
        AnimePlaylistFilterResult? filtered;
        String? probeText;
        Uri? probeBase;
        int? probeIndex;
        for (final index in order) {
          try {
            final String text;
            final Uri uri;
            if (snap != null &&
                snap.prefetchedVariantIndex == index &&
                snap.prefetchedVariantText != null &&
                snap.prefetchedVariantBase != null) {
              text = snap.prefetchedVariantText!;
              uri = snap.prefetchedVariantBase!;
            } else {
              final probe = await client.get(
                variants[index].toString(),
                headers: stream.headers,
                cancelToken: cancelToken,
                timeout: const Duration(seconds: 8),
                retries: 1,
                verifySsl: verifySsl,
              );
              text = probe.text;
              uri = probe.uri;
            }
            filtered = filterMediaPlaylist(
              text,
              uri,
              removeAds: enabled,
              assumeVod: true,
            );
            probeText = text;
            probeBase = uri;
            probeIndex = index;
            break;
          } catch (error) {
            debugPrint('[anime] master variant probe failed: $error');
          }
        }
        if (filtered == null ||
            probeText == null ||
            probeBase == null ||
            probeIndex == null) {
          return original;
        }
        final proxyable = isVodMediaPlaylist(probeText) || filtered.modified;
        if (!proxyable) {
          return AnimeAdFilterResult(
            url: stream.url,
            skipped: filtered.skipped,
            knownDuration: filtered.knownDuration,
          );
        }
        final server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
          shared: false,
        );
        final proxy = HlsAdFilterProxy._(
          server,
          _newToken(),
          client,
          Map<String, String>.of(stream.headers),
          response.text,
          base,
          variants,
          null,
          skipped: filtered.skipped,
          removeAds: enabled,
          verifySsl: verifySsl,
          prefetchedVariantIndex: probeIndex,
          prefetchedVariantText: probeText,
          prefetchedVariantBase: probeBase,
        );
        await proxy._serve();
        debugPrint('[anime] playlist proxy ${proxy.url}');
        return AnimeAdFilterResult(
          url: proxy.url.toString(),
          skipped: filtered.skipped,
          knownDuration: filtered.knownDuration,
          proxy: proxy,
        );
      }
      final filtered = filterMediaPlaylist(
        response.text,
        base,
        removeAds: enabled,
        assumeVod: true,
      );
      final proxyable = isVodMediaPlaylist(response.text) || filtered.modified;
      if (!proxyable) {
        return AnimeAdFilterResult(
          url: stream.url,
          skipped: filtered.skipped,
          knownDuration: filtered.knownDuration,
        );
      }
      final mediaText = rewriteMediaPlaylistUris(
        filtered.modified ? filtered.text : response.text,
        base,
      );
      final server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
        shared: false,
      );
      final proxy = HlsAdFilterProxy._(
        server,
        _newToken(),
        client,
        Map<String, String>.of(stream.headers),
        null,
        null,
        const <Uri>[],
        mediaText,
        skipped: filtered.skipped,
        removeAds: enabled,
        verifySsl: verifySsl,
      );
      await proxy._serve();
      debugPrint('[anime] playlist proxy ${proxy.url}');
      return AnimeAdFilterResult(
        url: proxy.url.toString(),
        skipped: filtered.skipped,
        knownDuration: filtered.knownDuration,
        proxy: proxy,
      );
    } catch (error) {
      debugPrint('[anime] playlist proxy skipped: $error');
      return original;
    }
  }

  static int _preferredVariantIndex(
    List<AnimeMasterVariantInfo> infos,
    int? preferred,
  ) {
    if (preferred != null && preferred >= 0 && preferred < infos.length) {
      return preferred;
    }
    var best = 0;
    for (var index = 1; index < infos.length; index++) {
      if (infos[index].bandwidth > infos[best].bandwidth) best = index;
    }
    return best;
  }

  static String _newToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<void> _serve() async {
    _server.listen(
      (request) async {
        try {
          await _handle(request);
        } catch (error) {
          debugPrint('[anime] ad proxy request failed: $error');
          try {
            request.response.statusCode = HttpStatus.badGateway;
            await request.response.close();
          } catch (_) {}
        }
      },
      onError: (Object error) {
        debugPrint('[anime] ad proxy server error: $error');
      },
    );
    // `HttpServer.bind` has already bound the loopback port; yield once so the
    // listener is active before the URL is handed to mpv.
    await Future<void>.delayed(Duration.zero);
    debugPrint('[anime] playlist proxy listening 127.0.0.1:${_server.port}');
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.method != 'GET' && request.method != 'HEAD') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return;
    }
    final segments = request.uri.pathSegments;
    if (segments.length < 2 || segments.first != _token) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final kind = segments[1];
    if (kind == 'master.m3u8' && _masterText != null && _masterBase != null) {
      final rewritten = rewriteMasterPlaylist(
        _masterText,
        _masterBase,
        (index) => 'http://127.0.0.1:${_server.port}/$_token/v/$index.m3u8',
      );
      await _writePlaylist(request, rewritten.text);
      return;
    }
    if (kind == 'media.m3u8' && _mediaText != null) {
      await _writePlaylist(request, _mediaText);
      return;
    }
    if (kind == 'v' && segments.length >= 3) {
      final name = segments[2];
      final index = int.tryParse(
        name.endsWith('.m3u8') ? name.substring(0, name.length - 5) : name,
      );
      if (index == null || index < 0 || index >= _variants.length) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      await _serveVariant(request, index);
      return;
    }
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  Future<void> _serveVariant(HttpRequest request, int index) async {
    final cached = _variantCache[index];
    if (cached != null) {
      await _writePlaylist(request, cached);
      return;
    }
    final variantUri = _variants[index];
    try {
      final String text;
      final Uri base;
      if (_prefetchedVariantIndex == index &&
          _prefetchedVariantText != null &&
          _prefetchedVariantBase != null) {
        text = _prefetchedVariantText;
        base = _prefetchedVariantBase;
      } else {
        final response = await _client.get(
          variantUri.toString(),
          headers: _headers,
          timeout: const Duration(seconds: 8),
          retries: 1,
          verifySsl: _verifySsl,
        );
        text = response.text;
        base = response.uri;
      }
      final filtered = filterMediaPlaylist(
        text,
        base,
        removeAds: _removeAds,
        assumeVod: true,
      );
      // A clean VOD playlist is still served locally so the next-episode
      // prefetch can skip the initial CDN request; live/event playlists keep
      // the original URL because a local snapshot would go stale.
      final proxyable = isVodMediaPlaylist(text) || filtered.modified;
      if (!proxyable) {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          variantUri.toString(),
        );
        await request.response.close();
        return;
      }
      final served = rewriteMediaPlaylistUris(
        filtered.modified ? filtered.text : text,
        base,
      );
      _variantCache[index] = served;
      await _writePlaylist(request, served);
    } catch (error) {
      debugPrint('[anime] playlist proxy variant fallback: $error');
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        variantUri.toString(),
      );
      await request.response.close();
    }
  }

  Future<void> _writePlaylist(HttpRequest request, String text) async {
    final response = request.response;
    response.headers.contentType = ContentType(
      'application',
      'vnd.apple.mpegurl',
      charset: 'utf-8',
    );
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('Access-Control-Allow-Origin', '*');
    if (request.method == 'HEAD') {
      await response.close();
      return;
    }
    response.write(text);
    await response.close();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    unawaited(_server.close(force: true));
  }
}
