import '../../models/danmaku_comment.dart';
import '../../models/danmaku_filter.dart';

/// Represents a playback-ready danmaku entry emitted to the canvas renderer.
class MergedDanmakuEntry {
  const MergedDanmakuEntry({
    required this.comment,
    this.repeatCount = 1,
  });

  final DanmakuComment comment;
  final int repeatCount;
}

/// Deterministic sliding-window duplicate merger for timeline danmaku feeds.
///
/// Leaves the source list untouched so density waveforms, danmaku pool totals,
/// and hover inspection keep full fidelity while collapsing dense identical text
/// spikes within [window] into a single representative with a repeat count.
class DanmakuMerger {
  DanmakuMerger._();

  static const Duration defaultWindow = Duration(seconds: 10);

  /// Normalizes danmaku text so trimming, repeated spaces, and ASCII casing
  /// differences collapse deterministically while preserving CJK distinction.
  static String normalizeKey(String text) {
    final len = text.length;
    var start = 0;
    while (start < len && _isWhitespace(text.codeUnitAt(start))) {
      start++;
    }
    if (start >= len) return '';
    var end = len;
    while (end > start && _isWhitespace(text.codeUnitAt(end - 1))) {
      end--;
    }

    var needsRewrite = false;
    var hasUpperAscii = false;
    var hasExtendedCase = false;
    var prevSpace = false;

    for (var i = start; i < end; i++) {
      final code = text.codeUnitAt(i);
      if (_isWhitespace(code)) {
        if (code != 0x20 || prevSpace) needsRewrite = true;
        prevSpace = true;
      } else {
        prevSpace = false;
        if (code >= 0x41 && code <= 0x5A) {
          hasUpperAscii = true;
        } else if ((code >= 0x00C0 && code < 0x3000) ||
            (code >= 0xFF21 && code <= 0xFF3A) ||
            (code >= 0xD800 && code <= 0xDFFF)) {
          hasExtendedCase = true;
        }
      }
    }

    if (!needsRewrite && !hasUpperAscii && !hasExtendedCase) {
      return start == 0 && end == len ? text : text.substring(start, end);
    }
    if (!needsRewrite && !hasExtendedCase) {
      final slice = start == 0 && end == len ? text : text.substring(start, end);
      return slice.toLowerCase();
    }

    final buffer = StringBuffer();
    prevSpace = false;
    for (var i = start; i < end; i++) {
      final code = text.codeUnitAt(i);
      if (_isWhitespace(code)) {
        if (!prevSpace) {
          buffer.writeCharCode(0x20);
          prevSpace = true;
        }
      } else {
        prevSpace = false;
        buffer.writeCharCode(
          code >= 0x41 && code <= 0x5A ? code + 32 : code,
        );
      }
    }
    final normalized = buffer.toString();
    return hasExtendedCase ? normalized.toLowerCase() : normalized;
  }

  static bool _isWhitespace(int code) {
    if (code == 0x20) return true;
    if (code <= 0x1F) return code >= 0x09 && code <= 0x0D;
    if (code < 0x85) return false;
    if (code == 0x85 || code == 0xA0 || code == 0x1680) return true;
    if (code >= 0x2000 && code <= 0x200A) return true;
    return code == 0x2028 ||
        code == 0x2029 ||
        code == 0x202F ||
        code == 0x205F ||
        code == 0x3000 ||
        code == 0xFEFF;
  }

  /// Merges duplicate comments from time-sorted [comments] within [window].
  ///
  /// Blocked comments are excluded before counting so hidden or blocked senders
  /// never inflate repeat badges. Self-sent (`local-`) comments are emitted
  /// standalone and never swallowed into existing groups.
  static List<MergedDanmakuEntry> merge(
    List<DanmakuComment> comments, {
    DanmakuFilter? filter,
    bool enabled = true,
    Duration window = defaultWindow,
  }) {
    if (comments.isEmpty) return const [];
    if (!enabled) {
      return [
        for (final comment in comments)
          if (filter == null || !filter.blocks(comment))
            MergedDanmakuEntry(comment: comment),
      ];
    }

    final output = <MergedDanmakuEntry>[];
    final activeGroups = <String, _MergeGroup>{};

    for (final comment in comments) {
      if (filter != null && filter.blocks(comment)) continue;

      if (comment.dmid.startsWith('local-')) {
        output.add(MergedDanmakuEntry(comment: comment));
        continue;
      }

      final key = normalizeKey(comment.text);
      if (key.isEmpty) {
        output.add(MergedDanmakuEntry(comment: comment));
        continue;
      }

      final existing = activeGroups[key];
      if (existing != null && comment.time - existing.firstTime <= window) {
        existing.count += 1;
        output[existing.slot] = MergedDanmakuEntry(
          comment: existing.representative,
          repeatCount: existing.count,
        );
        continue;
      }

      final slot = output.length;
      output.add(MergedDanmakuEntry(comment: comment));
      activeGroups[key] = _MergeGroup(
        firstTime: comment.time,
        representative: comment,
        slot: slot,
      );
    }

    return output;
  }
}

class _MergeGroup {
  _MergeGroup({
    required this.firstTime,
    required this.representative,
    required this.slot,
  });

  final Duration firstTime;
  final DanmakuComment representative;
  final int slot;
  int count = 1;
}
