/// Bangumi cover URL normalizer and lossless `/r/<width>/` resizer.
///
/// The raw URLs returned by Bangumi use `lain.bgm.tv` and may point at the
/// small `c/m/s/g` cover variants. The app serves them through a configurable
/// reverse proxy (currently an IP + HTTP mirror), so the source scheme is
/// normalized to HTTPS *before* the host is replaced; the final request keeps
/// the proxy base's own scheme. Forcing HTTPS on the IP mirror would fail the
/// certificate check.
abstract final class BangumiImageHelper {
  static const defaultImageBaseUrl = 'https://lain.bgm.tv';

  static const _coverMarker = '/pic/cover/';
  static final _resizePattern = RegExp(r'/r/\d+/');
  static final _smallCoverPattern = RegExp(r'/pic/cover/(?:c|m|s|g)/');

  /// True when [rawUrl] is a Bangumi cover (or one already mounted on the
  /// configured proxy base) and therefore eligible for `/r/<width>/`.
  static bool isBangumiCover(String rawUrl, {String imageBaseUrl = ''}) {
    final uri = _parseUrl(rawUrl);
    if (uri == null || !uri.path.contains(_coverMarker)) return false;
    final base = _parseBase(imageBaseUrl);
    final host = uri.host.toLowerCase();
    return host == 'lain.bgm.tv' || (base != null && _underBase(uri, base));
  }

  /// Formats a Bangumi cover URL.
  ///
  /// [width] > 0 inserts `/r/<width>/`; `width <= 0` only canonicalizes the
  /// host/path. [stripResize] removes an existing `/r/<n>/` (used for the
  /// one-shot fallback to the original cover). Non-Bangumi URLs are returned
  /// unchanged apart from the protocol-relative `//` normalization.
  static String formatCoverUrl(
    String rawUrl, {
    int width = 400,
    String imageBaseUrl = '',
    bool stripResize = false,
  }) {
    var value = rawUrl.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('//')) value = 'https:$value';
    final uri = _parseUrl(value);
    if (uri == null) return value;
    final base = _parseBase(imageBaseUrl);
    final host = uri.host.toLowerCase();
    final isLain = host == 'lain.bgm.tv';
    final isBase = base != null && _underBase(uri, base);
    if ((!isLain && !isBase) || !uri.path.contains(_coverMarker)) {
      return value;
    }

    // Upgrade the original lain.bgm.tv source before replacing it. The
    // configured proxy base keeps its own scheme (IP + HTTP on this build).
    var normalized = uri;
    if (isLain && uri.scheme == 'http') {
      normalized = uri.replace(scheme: 'https');
    }

    final basePath = base == null ? '' : _trimmedPath(base.path);
    var path = normalized.path;
    if (basePath.isNotEmpty &&
        (path == basePath || path.startsWith('$basePath/'))) {
      path = path.substring(basePath.length);
      if (path.isEmpty) path = '/';
    }
    path = path.replaceFirst(_smallCoverPattern, '/pic/cover/l/');
    if (stripResize) {
      path = path.replaceFirst(RegExp(r'^/r/\d+'), '');
    } else if (width > 0 && !_resizePattern.hasMatch(path)) {
      path = '/r/$width$path';
    }

    if (base != null) {
      return Uri(
        scheme: base.scheme,
        userInfo: base.userInfo,
        host: base.host,
        port: base.hasPort ? base.port : null,
        path: '$basePath$path',
        query: normalized.hasQuery ? normalized.query : null,
        fragment: normalized.hasFragment ? normalized.fragment : null,
      ).toString();
    }
    return normalized.replace(path: path).toString();
  }

  /// Rewrites any `lain.bgm.tv` image asset (such as `/pic/crt/` character
  /// portraits or CV avatars) to the configured reverse proxy without applying
  /// cover-only `/r/<width>/` or `/pic/cover/l/` transforms.
  static String formatAssetUrl(String rawUrl, {String imageBaseUrl = ''}) {
    var value = rawUrl.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('//')) value = 'https:$value';
    final uri = _parseUrl(value);
    if (uri == null) return value;
    final base = _parseBase(imageBaseUrl);
    final host = uri.host.toLowerCase();
    final isLain = host == 'lain.bgm.tv';
    final isBase = base != null && _underBase(uri, base);
    if (!isLain && !isBase) return value;

    var normalized = uri;
    if (isLain && uri.scheme == 'http') {
      normalized = uri.replace(scheme: 'https');
    }
    if (base == null) return normalized.toString();

    final basePath = _trimmedPath(base.path);
    var path = normalized.path;
    if (basePath.isNotEmpty &&
        (path == basePath || path.startsWith('$basePath/'))) {
      path = path.substring(basePath.length);
      if (path.isEmpty) path = '/';
    }
    return Uri(
      scheme: base.scheme,
      userInfo: base.userInfo,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '$basePath$path',
      query: normalized.hasQuery ? normalized.query : null,
      fragment: normalized.hasFragment ? normalized.fragment : null,
    ).toString();
  }

  static Uri? _parseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return uri;
  }

  static Uri? _parseBase(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return _parseUrl(defaultImageBaseUrl);
    final withScheme = trimmed.startsWith('//') ? 'https:$trimmed' : trimmed;
    return _parseUrl(withScheme);
  }

  static bool _underBase(Uri uri, Uri base) {
    if (uri.host.toLowerCase() != base.host.toLowerCase()) return false;
    final basePath = _trimmedPath(base.path);
    if (basePath.isEmpty) return true;
    return uri.path == basePath || uri.path.startsWith('$basePath/');
  }

  static String _trimmedPath(String path) {
    var value = path;
    while (value.length > 1 && value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value == '/' ? '' : value;
  }
}
