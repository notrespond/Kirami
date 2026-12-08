import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../models/comment_item.dart';
import '../../ui/widgets/bili_network_image.dart';
import '../comment/comment_cloud_link_parser.dart';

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
    r'(?:(?:www\.|m\.)?bilibili\.com/(?:video|bangumi|read|opus)|b23\.tv)/[A-Za-z0-9_\-/?=&%+#]+',
    caseSensitive: false,
  );

  static final RegExp _leadingUrlBoundary = RegExp(r'[A-Za-z0-9_-]');

  static final RegExp timecodePattern = RegExp(
    r'(?<![\d:])(\d{1,2}:\d{2}(?::\d{2})?)(?![\d:])',
  );

  static final RegExp replyPrefixPattern = RegExp(
    r'^回复\s+@([^\s:：]+)\s*[:：]',
  );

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
    return 'https://$trimmed';
  }

  /// Returns whether [text] contains any recognized clickable URL.
  static bool hasLink(String text) =>
      text.isNotEmpty && _findLinkRanges(text).isNotEmpty;

  static List<({int start, int end})> _findLinkRanges(String text) {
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
      tryAdd(m.start, m.start + cleaned.length);
    }
    for (final cloudMatch in CommentCloudLinkParser.findRawUrlMatches(text)) {
      tryAdd(cloudMatch.start, cloudMatch.end);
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
    ValueChanged<Duration>? onSeek,
    ValueChanged<String>? onOpenLink,
    CommentLinkTapCallback? onTapLink,
    List<TapGestureRecognizer>? recognizers,
    bool highlightReplyMention = false,
  }) {
    final spans = <InlineSpan>[];
    var index = 0;
    while (index < message.length) {
      CommentEmote? matched;
      for (final emote in emotes) {
        if (emote.key.isNotEmpty && message.startsWith(emote.key, index)) {
          if (matched == null || emote.key.length > matched.key.length) {
            matched = emote;
          }
        }
      }
      if (matched != null) {
        final isLarge = matched.height >= 36 || matched.width >= 36;
        final displayHeight = isLarge ? 34.0 : 22.0;
        final aspect = matched.height > 0
            ? (matched.width / matched.height).clamp(0.5, 2.0)
            : 1.0;
        final displayWidth = displayHeight * aspect;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: CommentEmoteSpanBox(
              url: matched.url,
              width: displayWidth,
              height: displayHeight,
            ),
          ),
        );
        index += matched.key.length;
      } else {
        var next = index + 1;
        while (next < message.length &&
            !emotes.any(
              (emote) =>
                  emote.key.isNotEmpty && message.startsWith(emote.key, next),
            )) {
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
        );
        index = next;
      }
    }
    return TextSpan(children: spans);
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
  }) {
    final linkRanges = _findLinkRanges(text);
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
          TapGestureRecognizer? recognizer;
          if (onTapLink != null || onOpenLink != null) {
            final normalized = normalizeLinkUrl(raw);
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
          spans.add(
            TextSpan(
              text: raw,
              recognizer: recognizer,
              style: TextStyle(
                color: primaryColor,
                decoration: TextDecoration.underline,
                decorationColor: primaryColor.withValues(alpha: 0.45),
              ),
            ),
          );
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
    );
  }
}
