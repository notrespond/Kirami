import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../models/comment_item.dart';
import '../../ui/widgets/bili_network_image.dart';
import '../comment/comment_cloud_link_parser.dart';
import '../player/video_link.dart';

const double _kMaxBiliJumpTitleWidth = 240.0;

typedef CommentLinkTapCallback =
    void Function(String url, Offset? globalPosition);

/// Parses Bilibili comment text into rich [InlineSpan] segments supporting:
/// - Special and large emotes (`[Mujica_xxx]`, `[tv_doge]`, etc.)
/// - HTTP(S), cloud-share, and Bilibili URLs
/// - Video playback timecodes (`mm:ss` and `h:mm:ss` / `hh:mm:ss`)
/// - Optional `@mention` primary highlighting in nested replies
class BiliEmoteParser {
  BiliEmoteParser._();

  static final RegExp httpUrlPattern = RegExp(
    r"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+",
    caseSensitive: false,
  );

  static final RegExp bareBiliUrlPattern = RegExp(
    r'(?:(?:www\.|m\.|live\.|space\.)?bilibili\.com|b23\.tv)/[A-Za-z0-9_\-/?=&%+#]+',
    caseSensitive: false,
  );

  static final RegExp protocolRelativeBiliUrlPattern = RegExp(
    r"//(?:(?:www|m|live|space)\.)?bilibili\.com/[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+",
    caseSensitive: false,
  );

  static final RegExp _leadingUrlBoundary = RegExp(r'[A-Za-z0-9_-]');

  static final RegExp timecodePattern = RegExp(
    r'(?<![\d:])(\d{1,2}:\d{2}(?::\d{2})?)(?![\d:])',
  );

  static final RegExp replyPrefixPattern = RegExp(
    r'^回复\s+@([^\s:：]+)\s*[:：]',
  );

  static final RegExp _leadingReplyPrefixWithSpace = RegExp(
    r'^回复\s+@[^\s:：]+\s*[:：]\s*',
  );

  /// Strips Bilibili's auto-generated leading `回复 @昵称 :` prefix for display
  /// inside visual thread trees, preserving the original string if stripping
  /// would leave an empty body.
  static String stripLeadingReplyPrefix(String message) {
    final match = _leadingReplyPrefixWithSpace.firstMatch(message);
    if (match == null) return message;
    final stripped = message.substring(match.end);
    return stripped.isEmpty ? message : stripped;
  }

  static final RegExp mentionPattern = RegExp(
    r'(?<![\w.])@([A-Za-z0-9_\-\u4e00-\u9fa5]{1,32})',
  );

  /// Parses `mm:ss` or `h:mm:ss` strings into a [Duration], or `null` if invalid.
  static Duration? parseTimecode(String value) {
    final parts = value.split(':');
    if (parts.length == 2) {
      final minutes = int.tryParse(parts[0]);
      final seconds = int.tryParse(parts[1]);
      if (minutes == null || seconds == null || seconds >= 60) return null;
      return Duration(minutes: minutes, seconds: seconds);
    }
    if (parts.length == 3) {
      final hours = int.tryParse(parts[0]);
      final minutes = int.tryParse(parts[1]);
      final seconds = int.tryParse(parts[2]);
      if (hours == null ||
          minutes == null ||
          seconds == null ||
          minutes >= 60 ||
          seconds >= 60) {
        return null;
      }
      return Duration(hours: hours, minutes: minutes, seconds: seconds);
    }
    return null;
  }

  /// Extracts placeholder dimensions matching the [InlineSpan]s produced by
  /// [buildRichSpan] for accurate multi-line overflow measurement.
  static List<PlaceholderDimensions> measurePlaceholders(
    TextSpan span, {
    required double fontSize,
  }) {
    final dimensions = <PlaceholderDimensions>[];
    void visit(InlineSpan node) {
      if (node is WidgetSpan) {
        final child = node.child;
        if (child is CommentEmoteSpanBox) {
          dimensions.add(
            PlaceholderDimensions(
              size: Size(child.width + 2, child.height),
              alignment: PlaceholderAlignment.middle,
            ),
          );
        } else if (child is BiliJumpUrlSpanBox) {
          final title = child.item.title.isNotEmpty
              ? child.item.title
              : child.item.rawKey;
          final painter = TextPainter(
            text: TextSpan(
              text: title,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w500,
              ),
            ),
            maxLines: 1,
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: _kMaxBiliJumpTitleWidth);
          final width = (14.0 + 3.0 + painter.width + 2.0).clamp(
            0.0,
            _kMaxBiliJumpTitleWidth + 19.0,
          );
          painter.dispose();
          dimensions.add(
            PlaceholderDimensions(
              size: Size(width, fontSize * 1.45 + 2),
              alignment: PlaceholderAlignment.middle,
            ),
          );
        } else {
          dimensions.add(
            PlaceholderDimensions(
              size: Size(fontSize * 3.6, fontSize * 1.25),
              alignment: PlaceholderAlignment.middle,
            ),
          );
        }
      } else if (node is TextSpan && node.children != null) {
        for (final child in node.children!) {
          visit(child);
        }
      }
    }

    visit(span);
    return dimensions;
  }

  /// Normalizes a matched web or bare cloud/Bilibili URL to an HTTP(S) string.
  static String normalizeLinkUrl(String raw) {
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    return 'https://$trimmed';
  }

  /// Returns whether [text] contains any recognized clickable URL.
  static bool hasLink(String text) =>
      text.isNotEmpty && _findLinkRanges(text).isNotEmpty;

  static List<({int start, int end})> _findLinkRanges(
    String text, {
    bool detectExternal = true,
  }) {
    final ranges = <({int start, int end})>[];
    void tryAdd(int start, int end) {
      for (final existing in ranges) {
        if (start < existing.end && end > existing.start) return;
      }
      ranges.add((start: start, end: end));
    }

    for (final m in httpUrlPattern.allMatches(text)) {
      if (m.start > 0 && _leadingUrlBoundary.hasMatch(text[m.start - 1])) {
        continue;
      }
      final cleaned = CommentCloudLinkParser.trimTrailingLinkPunctuation(
        m.group(0)!,
      );
      if (cleaned.isEmpty) continue;
      final uri = Uri.tryParse(cleaned);
      if (uri == null || uri.host.isEmpty) continue;
      if (!detectExternal && !isBiliInternalUrl(cleaned)) continue;
      tryAdd(m.start, m.start + cleaned.length);
    }
    for (final m in protocolRelativeBiliUrlPattern.allMatches(text)) {
      if (m.start > 0 && _leadingUrlBoundary.hasMatch(text[m.start - 1])) {
        continue;
      }
      final cleaned = CommentCloudLinkParser.trimTrailingLinkPunctuation(
        m.group(0)!,
      );
      if (cleaned.isEmpty) continue;
      tryAdd(m.start, m.start + cleaned.length);
    }
    if (detectExternal) {
      for (final cloudMatch in CommentCloudLinkParser.findRawUrlMatches(text)) {
        tryAdd(cloudMatch.start, cloudMatch.end);
      }
    }
    for (final m in bareBiliUrlPattern.allMatches(text)) {
      if (m.start > 0 && _leadingUrlBoundary.hasMatch(text[m.start - 1])) {
        continue;
      }
      final cleaned = CommentCloudLinkParser.trimTrailingLinkPunctuation(
        m.group(0)!,
      );
      if (cleaned.isEmpty) continue;
      tryAdd(m.start, m.start + cleaned.length);
    }
    ranges.sort((a, b) => a.start.compareTo(b.start));
    return ranges;
  }

  static TextSpan buildRichSpan({
    required String message,
    required List<CommentEmote> emotes,
    required Color primaryColor,
    List<BiliJumpUrlItem> jumpUrls = const [],
    ValueChanged<Duration>? onSeek,
    ValueChanged<String>? onOpenLink,
    CommentLinkTapCallback? onTapLink,
    List<TapGestureRecognizer>? recognizers,
    bool highlightReplyMention = false,
    double? fontSize,
    bool detectExternalLinks = true,
  }) {
    final linkFontSize = fontSize ?? 14.0;
    final usableJumps = [
      for (final item in jumpUrls)
        if (item.isUsable) item,
    ]..sort((a, b) => b.rawKey.length.compareTo(a.rawKey.length));
    final linkRanges = _findLinkRanges(
      message,
      detectExternal: detectExternalLinks,
    );
    final linkByStart = <int, ({int start, int end})>{
      for (final range in linkRanges) range.start: range,
    };
    final spans = <InlineSpan>[];
    var index = 0;

    bool hasEmoteAt(int position) {
      for (final emote in emotes) {
        if (emote.key.isNotEmpty &&
            emote.isImage &&
            message.startsWith(emote.key, position)) {
          return true;
        }
      }
      return false;
    }

    bool hasJumpAt(int position) {
      for (final item in usableJumps) {
        if (item.rawKey.isNotEmpty && message.startsWith(item.rawKey, position)) {
          return true;
        }
      }
      return false;
    }

    bool isTokenStart(int position) =>
        hasEmoteAt(position) ||
        linkByStart.containsKey(position) ||
        hasJumpAt(position);

    while (index < message.length) {
      // Emotes win over jump_url entries with the same token text, so a garb
      // emote like `[Mujica_xxx]` never turns into a link.
      CommentEmote? matchedEmote;
      for (final emote in emotes) {
        if (emote.key.isNotEmpty &&
            emote.isImage &&
            message.startsWith(emote.key, index)) {
          if (matchedEmote == null || emote.key.length > matchedEmote.key.length) {
            matchedEmote = emote;
          }
        }
      }
      if (matchedEmote != null) {
        final isLarge = matchedEmote.height >= 36 || matchedEmote.width >= 36;
        final displayHeight = isLarge ? 34.0 : 22.0;
        final aspect = matchedEmote.height > 0
            ? (matchedEmote.width / matchedEmote.height).clamp(0.5, 2.0)
            : 1.0;
        final displayWidth = displayHeight * aspect;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: CommentEmoteSpanBox(
              url: matchedEmote.url,
              width: displayWidth,
              height: displayHeight,
            ),
          ),
        );
        index += matchedEmote.key.length;
        continue;
      }

      // Whole URL tokens are consumed before jump_url keys so a jump_url
      // prefix can never leave a trailing query suffix behind.
      final link = linkByStart[index];
      if (link != null) {
        final raw = message.substring(link.start, link.end);
        final normalized = normalizeLinkUrl(raw);
        final jump = _findJumpForUrl(normalized, usableJumps);
        if (jump != null) {
          spans.add(
            _buildBiliJumpSpan(
              item: jump,
              normalizedUrl: normalized,
              primaryColor: primaryColor,
              fontSize: linkFontSize,
              onOpenLink: onOpenLink,
              onTapLink: onTapLink,
            ),
          );
        } else if (isBiliInternalUrl(normalized)) {
          spans.add(
            _buildBiliJumpSpan(
              item: BiliJumpUrlItem(
                rawKey: raw,
                title: biliJumpSemanticTitle(normalized, rawKey: raw),
                url: normalized,
                prefixIconUrl: '',
                isWordSearch: false,
              ),
              normalizedUrl: normalized,
              primaryColor: primaryColor,
              fontSize: linkFontSize,
              onOpenLink: onOpenLink,
              onTapLink: onTapLink,
            ),
          );
        } else {
          spans.add(
            _buildPlainLinkSpan(
              raw: raw,
              normalized: normalized,
              primaryColor: primaryColor,
              onOpenLink: onOpenLink,
              onTapLink: onTapLink,
              recognizers: recognizers,
            ),
          );
        }
        index = link.end;
        continue;
      }

      BiliJumpUrlItem? matchedJump;
      for (final item in usableJumps) {
        if (item.rawKey.isNotEmpty && message.startsWith(item.rawKey, index)) {
          matchedJump = item;
          break;
        }
      }
      if (matchedJump != null) {
        final normalized = normalizeLinkUrl(matchedJump.url);
        spans.add(
          _buildBiliJumpSpan(
            item: matchedJump,
            normalizedUrl: normalized,
            primaryColor: primaryColor,
            fontSize: linkFontSize,
            onOpenLink: onOpenLink,
            onTapLink: onTapLink,
          ),
        );
        index += matchedJump.rawKey.length;
        continue;
      }

      var next = index + 1;
      while (next < message.length && !isTokenStart(next)) {
        next++;
      }
      final chunk = message.substring(index, next);
      _appendTextChunk(
        spans,
        chunk,
        primaryColor: primaryColor,
        onSeek: onSeek,
        onOpenLink: onOpenLink,
        onTapLink: onTapLink,
        recognizers: recognizers,
        highlightReplyMention: highlightReplyMention,
        linkFontSize: linkFontSize,
        detectExternalLinks: detectExternalLinks,
      );
      index = next;
    }
    return TextSpan(children: spans);
  }

  static final RegExp _urlLikePattern = RegExp(
    r'^(?:https?://|//)|(?:^|\.)bilibili\.com/|(?:^|\.)b23\.tv/',
    caseSensitive: false,
  );

  static bool _looksLikeUrlToken(String value) =>
      _urlLikePattern.hasMatch(value.trim());

  static String _stripUrlScheme(String value) {
    final trimmed = value.trim();
    if (trimmed.startsWith('//')) return trimmed;
    final index = trimmed.indexOf('://');
    if (index >= 0) return trimmed.substring(index + 1);
    return trimmed;
  }

  static final RegExp _alnumChar = RegExp(r'[A-Za-z0-9_]');
  static final RegExp _alnumStart = RegExp(r'^[A-Za-z0-9_]');

  static bool _containsJumpToken(String urlLower, String token) {
    final lower = token.toLowerCase();
    var from = 0;
    while (from < urlLower.length) {
      final index = urlLower.indexOf(lower, from);
      if (index < 0) return false;
      final beforeOk =
          index == 0 || !_alnumChar.hasMatch(urlLower[index - 1]);
      final end = index + lower.length;
      final afterOk = end >= urlLower.length || !_alnumChar.hasMatch(urlLower[end]);
      if (beforeOk && afterOk) return true;
      from = index + 1;
    }
    return false;
  }

  static BiliJumpUrlItem? _findJumpForUrl(
    String normalizedUrl,
    List<BiliJumpUrlItem> jumps,
  ) {
    if (jumps.isEmpty || normalizedUrl.isEmpty) return null;
    final urlNorm = _stripUrlScheme(normalizedUrl.toLowerCase());
    if (urlNorm.isEmpty) return null;
    BiliJumpUrlItem? best;
    var bestScore = -1;
    for (final item in jumps) {
      var score = -1;
      for (final candidate in [item.url, item.rawKey]) {
        final trimmed = candidate.trim();
        if (trimmed.isEmpty) continue;
        if (_looksLikeUrlToken(trimmed)) {
          final candidateNorm = _stripUrlScheme(trimmed.toLowerCase());
          if (candidateNorm.isEmpty) continue;
          if (urlNorm == candidateNorm) {
            score = 2000000 + candidateNorm.length;
          } else if (urlNorm.startsWith(candidateNorm)) {
            final remainder = urlNorm.substring(candidateNorm.length);
            if (remainder.isNotEmpty && !_alnumStart.hasMatch(remainder)) {
              final value = candidateNorm.length;
              if (value > score) score = value;
            }
          }
        } else if (isBiliJumpToken(trimmed) &&
            _containsJumpToken(urlNorm, trimmed)) {
          if (trimmed.length > score) score = trimmed.length;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    return best;
  }

  static bool isBiliInternalUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'bilibili.com' ||
        host.endsWith('.bilibili.com') ||
        host == 'b23.tv' ||
        host.endsWith('.b23.tv');
  }

  /// Returns the search keyword when [url] is a Bilibili search result page
  /// (`search.bilibili.com/all?keyword=...`), otherwise null.
  static String? biliSearchKeywordFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (host != 'search.bilibili.com') return null;
    final keyword =
        (uri.queryParameters['keyword'] ?? uri.queryParameters['q'] ?? '')
            .trim();
    return keyword.isEmpty ? null : keyword;
  }

  static String biliJumpSemanticTitle(String url, {String rawKey = ''}) {
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    final path = (uri?.path ?? '').toLowerCase();
    if (host == 'search.bilibili.com') {
      final keyword = biliSearchKeywordFromUrl(url);
      return keyword == null ? 'B站搜索' : '搜索「$keyword」';
    }
    if (host == 'b23.tv' || host.endsWith('.b23.tv')) return 'B站短链';
    if (host == 'live.bilibili.com') return '直播间';
    if (host == 'space.bilibili.com' || path.contains('/space/')) {
      return '用户主页';
    }
    if (path.contains('/video/')) {
      final bvid = extractBvid(url);
      return bvid == null ? '视频' : '视频 $bvid';
    }
    if (path.contains('/bangumi/play/')) {
      final match = RegExp(
        r'/(ss|ep)\d+',
        caseSensitive: false,
      ).firstMatch(path);
      return match == null ? '番剧' : '番剧 ${match.group(0)!.substring(1)}';
    }
    if (path.contains('/h5/mall/digital-card')) return '收藏集';
    if (path.contains('/read/cv')) {
      final match = RegExp(
        r'/cv\d+',
        caseSensitive: false,
      ).firstMatch(path);
      return match == null ? '专栏' : '专栏 ${match.group(0)!.substring(1)}';
    }
    if (path.contains('/opus/') || host == 't.bilibili.com') return '动态';
    if (path.contains('/list/')) return '收藏夹';
    final key = rawKey.trim();
    if (isBiliJumpToken(key)) {
      final lower = key.toLowerCase();
      if (lower.startsWith('bv') || lower.startsWith('av')) return '视频 $key';
      if (lower.startsWith('ss') || lower.startsWith('ep')) return '番剧 $key';
      if (lower.startsWith('cv')) return '专栏 $key';
    }
    return 'B站链接';
  }

  static IconData biliJumpIconFor(BiliJumpUrlItem item) {
    final source = '${item.url} ${item.rawKey}'.toLowerCase();
    if (source.contains('search.bilibili.com')) return Icons.search_rounded;
    if (source.contains('live.bilibili.com')) return Icons.live_tv_rounded;
    if (source.contains('space.bilibili.com') ||
        source.contains('/space/')) {
      return Icons.person_rounded;
    }
    if (source.contains('/h5/mall/digital-card')) {
      return Icons.collections_bookmark_rounded;
    }
    if (source.contains('/read/cv') ||
        RegExp(r'(^|[/?&=])cv\d+').hasMatch(source)) {
      return Icons.article_rounded;
    }
    if (source.contains('/opus/') || source.contains('t.bilibili.com')) {
      return Icons.dynamic_feed_rounded;
    }
    if (source.contains('/video/') ||
        RegExp(r'(^|[/?&=])bv[0-9a-z]{10}').hasMatch(source) ||
        RegExp(r'(^|[/?&=])av\d+').hasMatch(source)) {
      return Icons.smart_display_rounded;
    }
    if (source.contains('/bangumi/') ||
        RegExp(r'(^|[/?&=])(ss|ep)\d+').hasMatch(source)) {
      return Icons.movie_rounded;
    }
    if (source.contains('b23.tv')) return Icons.link_rounded;
    if (source.contains('/list/')) return Icons.bookmarks_rounded;
    return Icons.link_rounded;
  }

  static InlineSpan _buildBiliJumpSpan({
    required BiliJumpUrlItem item,
    required String normalizedUrl,
    required Color primaryColor,
    required double fontSize,
    required ValueChanged<String>? onOpenLink,
    required CommentLinkTapCallback? onTapLink,
  }) {
    final interactive = onTapLink != null || onOpenLink != null;
    final url = normalizedUrl.isNotEmpty ? normalizedUrl : item.url;
    final title = item.title.isNotEmpty
        ? item.title
        : biliJumpSemanticTitle(url, rawKey: item.rawKey);
    final resolved = title == item.title && url == item.url
        ? item
        : BiliJumpUrlItem(
            rawKey: item.rawKey,
            title: title,
            url: url,
            prefixIconUrl: item.prefixIconUrl,
            isWordSearch: item.isWordSearch,
          );
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: BiliJumpUrlSpanBox(
        item: resolved,
        primaryColor: primaryColor,
        fontSize: fontSize,
        onTap: interactive
            ? (position) {
                if (onTapLink != null) {
                  onTapLink(url, position);
                } else {
                  onOpenLink?.call(url);
                }
              }
            : null,
      ),
    );
  }

  static InlineSpan _buildPlainLinkSpan({
    required String raw,
    required String normalized,
    required Color primaryColor,
    required ValueChanged<String>? onOpenLink,
    required CommentLinkTapCallback? onTapLink,
    required List<TapGestureRecognizer>? recognizers,
  }) {
    TapGestureRecognizer? recognizer;
    if (onTapLink != null || onOpenLink != null) {
      Offset? tapPosition;
      recognizer = TapGestureRecognizer()
        ..onTapUp = (details) {
          tapPosition = details.globalPosition;
        }
        ..onTap = () {
          final pos = tapPosition;
          tapPosition = null;
          if (onTapLink != null) {
            onTapLink(normalized, pos);
          } else {
            onOpenLink?.call(normalized);
          }
        };
      recognizers?.add(recognizer);
    }
    return TextSpan(
      text: raw,
      recognizer: recognizer,
      mouseCursor: recognizer != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      style: TextStyle(
        color: primaryColor,
        decoration: TextDecoration.underline,
        decorationColor: primaryColor.withValues(alpha: 0.45),
      ),
    );
  }

  static void _appendTextChunk(
    List<InlineSpan> spans,
    String text, {
    required Color primaryColor,
    required ValueChanged<Duration>? onSeek,
    required ValueChanged<String>? onOpenLink,
    required CommentLinkTapCallback? onTapLink,
    required List<TapGestureRecognizer>? recognizers,
    required bool highlightReplyMention,
    required double linkFontSize,
    required bool detectExternalLinks,
  }) {
    final linkRanges = _findLinkRanges(text, detectExternal: detectExternalLinks);
    final hasSeek = onSeek != null && timecodePattern.hasMatch(text);
    final hasMention =
        highlightReplyMention && mentionPattern.hasMatch(text);
    if (linkRanges.isEmpty && !hasSeek && !hasMention) {
      spans.add(TextSpan(text: text));
      return;
    }

    final matches = <_TokenMatch>[
      for (final link in linkRanges)
        _TokenMatch(start: link.start, end: link.end, type: _TokenType.link),
    ];
    bool overlapsExisting(int start, int end) =>
        matches.any((existing) => start < existing.end && end > existing.start);

    if (hasSeek) {
      for (final m in timecodePattern.allMatches(text)) {
        if (overlapsExisting(m.start, m.end)) continue;
        final duration = parseTimecode(m.group(0)!);
        if (duration != null) {
          matches.add(
            _TokenMatch(
              start: m.start,
              end: m.end,
              type: _TokenType.timecode,
              duration: duration,
            ),
          );
        }
      }
    }
    if (hasMention) {
      for (final m in mentionPattern.allMatches(text)) {
        if (!overlapsExisting(m.start, m.end)) {
          matches.add(
            _TokenMatch(
              start: m.start,
              end: m.end,
              type: _TokenType.mention,
            ),
          );
        }
      }
    }
    if (matches.isEmpty) {
      spans.add(TextSpan(text: text));
      return;
    }
    matches.sort((a, b) => a.start.compareTo(b.start));

    var cursor = 0;
    for (final token in matches) {
      if (token.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, token.start)));
      }
      final raw = text.substring(token.start, token.end);
      switch (token.type) {
        case _TokenType.timecode:
          final duration = token.duration!;
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: CommentTimecodeChip(
                value: raw,
                onTap: () => onSeek!(duration),
              ),
            ),
          );
        case _TokenType.link:
          final normalized = normalizeLinkUrl(raw);
          if (isBiliInternalUrl(normalized)) {
            spans.add(
              _buildBiliJumpSpan(
                item: BiliJumpUrlItem(
                  rawKey: raw,
                  title: biliJumpSemanticTitle(normalized, rawKey: raw),
                  url: normalized,
                  prefixIconUrl: '',
                  isWordSearch: false,
                ),
                normalizedUrl: normalized,
                primaryColor: primaryColor,
                fontSize: linkFontSize,
                onOpenLink: onOpenLink,
                onTapLink: onTapLink,
              ),
            );
          } else {
            spans.add(
              _buildPlainLinkSpan(
                raw: raw,
                normalized: normalized,
                primaryColor: primaryColor,
                onOpenLink: onOpenLink,
                onTapLink: onTapLink,
                recognizers: recognizers,
              ),
            );
          }
        case _TokenType.mention:
          spans.add(
            TextSpan(
              text: raw,
              style: TextStyle(
                color: primaryColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          );
      }
      cursor = token.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
  }
}

enum _TokenType { link, timecode, mention }

class _TokenMatch {
  const _TokenMatch({
    required this.start,
    required this.end,
    required this.type,
    this.duration,
  });

  final int start;
  final int end;
  final _TokenType type;
  final Duration? duration;
}

class CommentEmoteSpanBox extends StatelessWidget {
  const CommentEmoteSpanBox({
    super.key,
    required this.url,
    required this.width,
    required this.height,
  });

  final String url;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: BiliNetworkImage(
        url: url,
        width: width,
        height: height,
        memCacheWidth: 112,
        preset: BiliImagePreset.original,
        fit: BoxFit.contain,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
      ),
    );
  }
}

/// Inline Bilibili link rendered as a local vector icon + semantic title.
/// Uses theme color, a 14x14 icon with 3px gap, no background, and a thin
/// underline plus slight brightening on hover.
class BiliJumpUrlSpanBox extends StatefulWidget {
  const BiliJumpUrlSpanBox({
    super.key,
    required this.item,
    required this.primaryColor,
    required this.fontSize,
    this.onTap,
  });

  final BiliJumpUrlItem item;
  final Color primaryColor;
  final double fontSize;
  final ValueChanged<Offset?>? onTap;

  @override
  State<BiliJumpUrlSpanBox> createState() => _BiliJumpUrlSpanBoxState();
}

class _BiliJumpUrlSpanBoxState extends State<BiliJumpUrlSpanBox> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final primary = widget.primaryColor;
    final hoverColor = brightness == Brightness.dark
        ? Color.lerp(primary, Colors.white, 0.22) ?? primary
        : Color.lerp(primary, Colors.black, 0.12) ?? primary;
    final color = _hovered ? hoverColor : primary;
    final item = widget.item;
    final title = item.title.isNotEmpty ? item.title : item.rawKey;
    final interactive = widget.onTap != null;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _kMaxBiliJumpTitleWidth),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(BiliEmoteParser.biliJumpIconFor(item), size: 14, color: color),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: widget.fontSize,
                height: 1.25,
                fontWeight: FontWeight.w500,
                decoration: _hovered
                    ? TextDecoration.underline
                    : TextDecoration.none,
                decorationColor: color.withValues(alpha: 0.72),
                decorationThickness: 1.0,
              ),
            ),
          ),
        ],
      ),
    );
    final body = MouseRegion(
      cursor: interactive
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: interactive
            ? (details) => widget.onTap!(details.globalPosition)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 1),
          child: row,
        ),
      ),
    );
    final searchKeyword = BiliEmoteParser.biliSearchKeywordFromUrl(item.url);
    final tooltip = searchKeyword != null
        ? '搜索「$searchKeyword」'
        : (item.url.isNotEmpty ? item.url : title);
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: SelectionContainer.disabled(child: body),
    );
  }
}

class CommentTimecodeChip extends StatelessWidget {
  const CommentTimecodeChip({
    super.key,
    required this.value,
    required this.onTap,
  });

  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: 18,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: SelectionContainer.disabled(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.play_arrow_rounded, size: 11, color: cs.primary),
                  const SizedBox(width: 1),
                  Text(
                    value,
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: 11,
                      height: 1,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
