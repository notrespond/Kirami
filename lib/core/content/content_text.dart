final _topicTagPattern = RegExp(r'#([^#\s]+)#');

/// Extracts deduplicated `#topic#` hashtags from a Bilibili description or
/// dynamic text without performing any network requests.
List<String> extractTopicTags(String text, {int limit = 8}) {
  if (text.isEmpty || limit <= 0) return const [];
  final tags = <String>[];
  for (final match in _topicTagPattern.allMatches(text)) {
    final tag = match.group(1)?.trim() ?? '';
    if (tag.isNotEmpty && !tags.contains(tag)) {
      tags.add(tag);
      if (tags.length >= limit) break;
    }
  }
  return List.unmodifiable(tags);
}

String normalizeMediaUrl(String value) {
  final url = value.trim();
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('http://')) return 'https://${url.substring(7)}';
  return url;
}

final _tags = RegExp(r'<[^>]*>');
final _entities = {
  '&amp;': '&',
  '&lt;': '<',
  '&gt;': '>',
  '&quot;': '"',
  '&#39;': "'",
  '&nbsp;': ' ',
};

String stripHtml(String value) {
  var text = value.replaceAll(_tags, '');
  for (final entry in _entities.entries) {
    text = text.replaceAll(entry.key, entry.value);
  }
  return text.trim();
}

String formatCount(int value) {
  if (value >= 100000000) {
    return '${(value / 100000000).toStringAsFixed(1)}亿';
  }
  if (value >= 10000) {
    return '${(value / 10000).toStringAsFixed(1)}万';
  }
  return '$value';
}

String formatSeconds(int seconds) {
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

String formatDateTime(DateTime? value) {
  if (value == null) return '';
  return '${value.year}-${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')} '
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}

String formatRelativeTime(DateTime? value, {DateTime? now}) {
  if (value == null) return '';
  final current = now ?? DateTime.now();
  final diff = current.difference(value);
  if (diff.isNegative) return '刚刚';
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes}分钟前';
  if (diff.inDays < 1) return '${diff.inHours}小时前';
  if (diff.inDays < 7) return '${diff.inDays}天前';
  return '${value.month}月${value.day}日';
}

int asInt(Object? value, {int fallback = 0}) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? fallback,
  _ => fallback,
};

double? asDouble(Object? value) => switch (value) {
  double v => v,
  num v => v.toDouble(),
  String v => double.tryParse(v),
  _ => null,
};

/// Resumes only when there is a meaningful position before the end.
int? resumeSeconds(
  Duration position,
  Duration duration, {
  bool completed = false,
}) {
  if (completed || position <= Duration.zero) return null;
  if (duration > Duration.zero && position >= duration) return null;
  return position.inSeconds;
}
