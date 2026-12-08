import '../../models/comment_item.dart';

enum CommentCloudProvider {
  baidu('百度网盘'),
  quark('夸克网盘'),
  aliyun('阿里云盘'),
  lanzou('蓝奏云'),
  pan123('123 云盘'),
  uc('UC 网盘'),
  tianyi('天翼云盘'),
  xunlei('迅雷云盘'),
  mobile('移动云盘'),
  pan115('115 网盘'),
  pikpak('PikPak'),
  weiyun('微云'),
  ctfile('城通网盘');

  const CommentCloudProvider(this.label);

  final String label;
}

class CommentCloudLink {
  const CommentCloudLink({
    required this.provider,
    required this.uri,
    required this.rawUrl,
    this.code,
  });

  final CommentCloudProvider provider;
  final Uri uri;
  final String rawUrl;
  final String? code;

  String get displayUrl {
    final full = uri.toString();
    if (full.startsWith('https://')) return full.substring(8);
    if (full.startsWith('http://')) return full.substring(7);
    return full;
  }

  String get copySummary {
    final extractionCode = code;
    if (extractionCode == null || extractionCode.isEmpty) {
      return uri.toString();
    }
    return '${uri.toString()} 提取码：$extractionCode';
  }
}

class RawCloudUrlMatch {
  const RawCloudUrlMatch({
    required this.provider,
    required this.uri,
    required this.rawUrl,
    required this.start,
    required this.end,
  });

  final CommentCloudProvider provider;
  final Uri uri;
  final String rawUrl;
  final int start;
  final int end;
}

class CommentCloudLinkParser {
  CommentCloudLinkParser._();

  static final RegExp _urlPattern = RegExp(
    r"(?:https?://)?(?:www\.)?(?:pan\.baidu\.com|yun\.baidu\.com|pan\.quark\.cn|alipan\.com|aliyundrive\.com|(?:[a-z0-9-]+\.)?lanzou[a-z0-9]*\.(?:com|cn|net|vip)|123(?:pan|684|865|912)\.(?:com|cn)|drive\.uc\.cn|cloud\.189\.cn|pan\.xunlei\.com|(?:caiyun|yun)\.139\.com|115(?:cdn)?\.com|anxia\.com|mypikpak\.com|share\.weiyun\.com|(?:[a-z0-9-]+\.)?ctfile\.com|t00y\.com)(?::\d+)?/[A-Za-z0-9_\-/?=&%+#~:@!*'(),;]{2,}",
    caseSensitive: false,
  );

  static final RegExp _codePattern = RegExp(
    r'(?:(?:提取码|访问码|取件码|验证码|校验码|分享码|解锁码|pwd|passcode|password)\s*[:：=是为]?\s*|(?:密码|口令|code)\s*[:：=是为]+\s*|(?:^|[\s,，。；;、()（）\[\]])码\s*[:：=]\s*)([A-Za-z0-9]{4,8})(?![A-Za-z0-9_])',
    caseSensitive: false,
  );

  static final RegExp _leadingHostBoundary = RegExp(r'[A-Za-z0-9_-]');
  static final RegExp _codeValuePattern = RegExp(r'^[A-Za-z0-9]{4,8}$');

  /// Finds recognized cloud-share URLs (with or without scheme) in [message].
  static List<RawCloudUrlMatch> findRawUrlMatches(String message) {
    if (message.isEmpty) return const [];
    final rawMatches = <RawCloudUrlMatch>[];
    for (final match in _urlPattern.allMatches(message)) {
      if (match.start > 0 &&
          _leadingHostBoundary.hasMatch(message[match.start - 1])) {
        continue;
      }
      final trimmedUrl = trimTrailingLinkPunctuation(match.group(0)!);
      if (trimmedUrl.isEmpty) continue;
      final uri = _parseHttpUri(trimmedUrl);
      if (uri == null) continue;
      final provider = providerForHost(uri.host);
      if (provider == null) continue;
      rawMatches.add(
        RawCloudUrlMatch(
          provider: provider,
          uri: uri,
          rawUrl: trimmedUrl,
          start: match.start,
          end: match.start + trimmedUrl.length,
        ),
      );
    }
    return rawMatches;
  }

  static List<CommentCloudLink> parse(
    String message, {
    List<String> jumpUrls = const [],
  }) {
    if (message.isEmpty && jumpUrls.isEmpty) return const [];
    final rawMatches = findRawUrlMatches(message);

    final claimedCodeStarts = <int>{};
    final parsed = <CommentCloudLink>[];
    final seenCanonical = <String, int>{};

    for (var i = 0; i < rawMatches.length; i++) {
      final current = rawMatches[i];
      final prevEnd = i > 0 ? rawMatches[i - 1].end : 0;
      final nextStart = i + 1 < rawMatches.length
          ? rawMatches[i + 1].start
          : message.length;

      var code = _extractCodeFromUri(current.uri);
      if (code == null) {
        final forwardEnd = (current.end + 80).clamp(current.end, nextStart);
        code = _extractNearbyCode(
          message,
          start: current.end,
          end: forwardEnd,
          claimedStarts: claimedCodeStarts,
        );
      }
      if (code == null) {
        final backwardStart = (current.start - 36).clamp(prevEnd, current.start);
        code = _extractNearbyCode(
          message,
          start: backwardStart,
          end: current.start,
          claimedStarts: claimedCodeStarts,
          preferLast: true,
        );
      }

      final candidate = CommentCloudLink(
        provider: current.provider,
        uri: current.uri,
        rawUrl: current.rawUrl,
        code: code,
      );
      _upsertDeduped(parsed, seenCanonical, candidate);
    }

    // Merge structured Bilibili jump_url entries (for cards or links omitted
    // from plain text, or to upgrade an existing text link with `?pwd=`).
    if (jumpUrls.isNotEmpty) {
      for (final rawJump in jumpUrls) {
        final cleaned = trimTrailingLinkPunctuation(rawJump.trim());
        if (cleaned.isEmpty) continue;
        final uri = _parseHttpUri(cleaned);
        if (uri == null) continue;
        final provider = providerForHost(uri.host);
        if (provider == null) continue;
        var code = _extractCodeFromUri(uri);
        if (code == null && rawMatches.isEmpty && message.isNotEmpty) {
          code = _extractNearbyCode(
            message,
            start: 0,
            end: message.length.clamp(0, 120),
            claimedStarts: claimedCodeStarts,
          );
        }
        _upsertDeduped(
          parsed,
          seenCanonical,
          CommentCloudLink(
            provider: provider,
            uri: uri,
            rawUrl: cleaned,
            code: code,
          ),
        );
      }
    }

    return parsed;
  }

  static List<CommentCloudLink> parseComment(CommentItem comment) =>
      parse(comment.message, jumpUrls: comment.jumpUrls);

  static CommentCloudProvider? providerForHost(String rawHost) {
    final host = rawHost.trim().toLowerCase();
    if (host.isEmpty) return null;
    if (host == 'pan.baidu.com' || host == 'yun.baidu.com') {
      return CommentCloudProvider.baidu;
    }
    if (host == 'pan.quark.cn') return CommentCloudProvider.quark;
    if (host == 'alipan.com' ||
        host == 'www.alipan.com' ||
        host == 'aliyundrive.com' ||
        host == 'www.aliyundrive.com') {
      return CommentCloudProvider.aliyun;
    }
    if (RegExp(r'^([a-z0-9-]+\.)?lanzou[a-z0-9]*\.(com|cn|net|vip)$')
        .hasMatch(host)) {
      return CommentCloudProvider.lanzou;
    }
    if (RegExp(r'^(www\.)?123(pan|684|865|912)\.(com|cn)$').hasMatch(host)) {
      return CommentCloudProvider.pan123;
    }
    if (host == 'drive.uc.cn') return CommentCloudProvider.uc;
    if (host == 'cloud.189.cn') return CommentCloudProvider.tianyi;
    if (host == 'pan.xunlei.com') return CommentCloudProvider.xunlei;
    if (host == 'caiyun.139.com' || host == 'yun.139.com') {
      return CommentCloudProvider.mobile;
    }
    if (host == '115.com' ||
        host == 'www.115.com' ||
        host == '115cdn.com' ||
        host == 'anxia.com') {
      return CommentCloudProvider.pan115;
    }
    if (host == 'mypikpak.com' || host == 'www.mypikpak.com') {
      return CommentCloudProvider.pikpak;
    }
    if (host == 'share.weiyun.com') return CommentCloudProvider.weiyun;
    if (host == 't00y.com' ||
        host == 'ctfile.com' ||
        RegExp(r'^[a-z0-9-]+\.ctfile\.com$').hasMatch(host)) {
      return CommentCloudProvider.ctfile;
    }
    return null;
  }

  static void _upsertDeduped(
    List<CommentCloudLink> target,
    Map<String, int> seenCanonical,
    CommentCloudLink candidate,
  ) {
    final key = _canonicalKey(candidate.uri);
    final existingIndex = seenCanonical[key];
    if (existingIndex == null) {
      seenCanonical[key] = target.length;
      target.add(candidate);
      return;
    }
    final existing = target[existingIndex];
    final preferNewUri =
        !existing.uri.hasQuery && candidate.uri.hasQuery;
    final mergedCode = existing.code ?? candidate.code;
    target[existingIndex] = CommentCloudLink(
      provider: existing.provider,
      uri: preferNewUri ? candidate.uri : existing.uri,
      rawUrl: preferNewUri ? candidate.rawUrl : existing.rawUrl,
      code: mergedCode,
    );
  }

  static String _canonicalKey(Uri uri) {
    final host = uri.host.toLowerCase();
    final path = uri.path.endsWith('/') && uri.path.length > 1
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    final fragment = uri.fragment;
    return fragment.isEmpty ? '$host$path' : '$host$path#$fragment';
  }

  static Uri? _parseHttpUri(String raw) {
    final normalized =
        raw.startsWith('http://') || raw.startsWith('https://')
        ? raw
        : 'https://$raw';
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (uri.path.isEmpty || uri.path == '/') return null;
    return uri;
  }

  /// Trims trailing sentence punctuation while keeping balanced parentheses.
  static String trimTrailingLinkPunctuation(String raw) {
    var value = raw.trim();
    const trailingPunctuation = '.,;!?。，；！？、】]」』》"”’\'';
    while (value.isNotEmpty) {
      final last = value[value.length - 1];
      if (trailingPunctuation.contains(last)) {
        value = value.substring(0, value.length - 1);
        continue;
      }
      if (last == ')' || last == '）') {
        final open = last == ')' ? '(' : '（';
        final openCount = open.allMatches(value).length;
        final closeCount = last.allMatches(value).length;
        if (closeCount > openCount) {
          value = value.substring(0, value.length - 1);
          continue;
        }
      }
      break;
    }
    return value;
  }

  static String? _extractCodeFromUri(Uri uri) {
    for (final key in const ['pwd', 'code', 'password', 'passcode']) {
      final value = uri.queryParameters[key]?.trim() ?? '';
      if (_isPlausibleCode(value)) return value;
    }
    return null;
  }

  static String? _extractNearbyCode(
    String message, {
    required int start,
    required int end,
    required Set<int> claimedStarts,
    bool preferLast = false,
  }) {
    if (end <= start) return null;
    final slice = message.substring(start, end);
    final candidates = _codePattern.allMatches(slice).toList();
    if (candidates.isEmpty) return null;
    final ordered = preferLast ? candidates.reversed : candidates;
    for (final match in ordered) {
      final absStart = start + match.start;
      if (claimedStarts.contains(absStart)) continue;
      final candidate = match.group(1)?.trim() ?? '';
      if (!_isPlausibleCode(candidate)) continue;
      claimedStarts.add(absStart);
      return candidate;
    }
    return null;
  }

  static bool _isPlausibleCode(String value) {
    if (!_codeValuePattern.hasMatch(value)) return false;
    final lower = value.toLowerCase();
    if (lower == 'http' || lower == 'https' || lower == 'html') return false;
    if (value.startsWith('BV') && value.length >= 8) return false;
    return true;
  }
}
