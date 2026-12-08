import 'package:dio/dio.dart';

import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';

/// Resolves an episode page or a direct media URL into a playable stream.
abstract interface class VideoStreamResolver {
  Future<AnimeResolvedStream> resolve(
    String episodePageUrl,
    AnimeSource source, {
    CancelToken? cancelToken,
  });
}

/// True when [value] already points at an `.m3u8` / `.mp4` resource.
///
/// Query parameters are ignored, and HTML pages are never treated as media
/// even when the path happens to contain a media-looking segment.
bool isDirectMediaUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return false;
  }
  final path = uri.path.toLowerCase();
  if (path.endsWith('.html') || path.endsWith('.htm')) return false;
  return path.contains('.m3u8') || path.contains('.mp4');
}

AnimeStreamKind streamKindForUrl(String value) {
  final path = Uri.tryParse(value)?.path.toLowerCase() ?? value.toLowerCase();
  if (path.contains('.m3u8')) return AnimeStreamKind.hls;
  if (path.contains('.mp4')) return AnimeStreamKind.mp4;
  return AnimeStreamKind.unknown;
}

String? resolveHttpUrl(Uri base, String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;
  value = value.replaceAll('&amp;', '&');
  final parsed = Uri.tryParse(value);
  if (parsed == null) return null;
  if (parsed.scheme == 'http' || parsed.scheme == 'https') {
    return _upgradeSameHostHttps(parsed, base).toString();
  }
  if (parsed.scheme.isNotEmpty) return null;
  final resolved = base.resolveUri(parsed);
  if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
  return resolved.toString();
}

/// 把同域的 http 链接升到 https，与服务器端 `upgrade_https` 的口径一致。
///
/// 实测 agedm.io：搜索页给出的详情链接是 `http://www.agedm.io/detail/...`，
/// 该站 http 入口在部分网络下直接超时（https 正常）。不升级会表现为
/// 「搜索能出结果、点进详情/播放就超时」。
Uri _upgradeSameHostHttps(Uri target, Uri base) {
  if (target.scheme != 'http' ||
      base.scheme != 'https' ||
      target.host.isEmpty ||
      target.host != base.host) {
    return target;
  }
  final port = target.hasPort && target.port != 80 ? target.port : null;
  return target.replace(scheme: 'https', port: port);
}
