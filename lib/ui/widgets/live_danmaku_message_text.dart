import 'package:flutter/material.dart';

import '../../core/constants/api_constants.dart';
import '../../models/live_room.dart';
import 'bili_network_image.dart';

/// Builds the inline spans for a live chat row body, replacing Bilibili emote
/// tokens (`[捂脸]`, member/room emotes) with image widgets and falling back to
/// a whole-danmaku `primaryEmote` when no inline token matches.
List<InlineSpan> buildLiveDanmakuMessageSpans(
  LiveDanmakuMessage message,
  TextStyle style,
) {
  final text = message.text;
  final sticker = message.stickerEmote;
  if (sticker != null && sticker.url.isNotEmpty) {
    return [_liveEmoteSpan(sticker, style, primary: true)];
  }
  final emotes = message.emotes;
  if (emotes.isEmpty) {
    final primary = message.stickerEmote ?? message.primaryEmote;
    if (primary != null && primary.url.isNotEmpty) {
      return [_liveEmoteSpan(primary, style, primary: true)];
    }
    return [TextSpan(text: text, style: style)];
  }
  final keys = emotes.keys.where((key) => key.isNotEmpty).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  if (keys.isEmpty) {
    return [TextSpan(text: text, style: style)];
  }
  final spans = <InlineSpan>[];
  var matchedAny = false;
  var index = 0;
  while (index < text.length) {
    String? matchedKey;
    for (final key in keys) {
      if (text.startsWith(key, index)) {
        matchedKey = key;
        break;
      }
    }
    if (matchedKey != null) {
      final emote = emotes[matchedKey]!;
      if (emote.url.isNotEmpty) {
        spans.add(_liveEmoteSpan(emote, style));
        matchedAny = true;
      } else {
        spans.add(TextSpan(text: matchedKey, style: style));
      }
      index += matchedKey.length;
      continue;
    }
    var next = index + 1;
    while (next < text.length &&
        !keys.any((key) => text.startsWith(key, next))) {
      next++;
    }
    spans.add(TextSpan(text: text.substring(index, next), style: style));
    index = next;
  }
  final primary = message.stickerEmote ?? message.primaryEmote;
  if (!matchedAny && primary != null && primary.url.isNotEmpty) {
    return [_liveEmoteSpan(primary, style, primary: true)];
  }
  return spans;
}

InlineSpan _liveEmoteSpan(
  LiveDanmakuEmote emote,
  TextStyle style, {
  bool primary = false,
}) {
  final sourceWidth = emote.width > 0 ? emote.width : 24;
  final sourceHeight = emote.height > 0 ? emote.height : sourceWidth;
  final large = primary || sourceWidth >= 64 || sourceHeight >= 64;
  final displayHeight = large ? 34.0 : 19.0;
  final aspect = sourceHeight > 0
      ? (sourceWidth / sourceHeight).clamp(0.5, 2.4)
      : 1.0;
  final displayWidth = (displayHeight * aspect).clamp(12.0, 110.0);
  return WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: SelectionContainer.disabled(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: BiliNetworkImage(
          url: emote.url,
          width: displayWidth,
          height: displayHeight,
          memCacheWidth: 112,
          preset: BiliImagePreset.original,
          headers: ApiConstants.liveImageHeaders,
          fit: BoxFit.contain,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          loadingPlaceholder: SizedBox(
            width: displayWidth,
            height: displayHeight,
          ),
          fallback: Text(
            emote.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(fontSize: 11),
          ),
        ),
      ),
    ),
  );
}
