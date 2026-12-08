enum SearchDirectKind { video, bangumi, live, user, shortLink }

class SearchDirectTarget {
  const SearchDirectTarget({
    required this.kind,
    required this.value,
    required this.label,
  });

  final SearchDirectKind kind;
  final String value;
  final String label;

  static SearchDirectTarget? parse(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(text);
    if (bv != null) {
      return SearchDirectTarget(
        kind: SearchDirectKind.video,
        value: bv.group(0)!,
        label: '直达视频 · ${bv.group(0)}',
      );
    }
    final av = RegExp(r'(?<![0-9A-Za-z])av(\d+)', caseSensitive: false)
        .firstMatch(text);
    if (av != null) {
      return SearchDirectTarget(
        kind: SearchDirectKind.video,
        value: av.group(1)!,
        label: '直达视频 · av${av.group(1)}',
      );
    }
    final live = RegExp(r'live\.bilibili\.com/(\d+)', caseSensitive: false)
        .firstMatch(text);
    if (live != null) {
      return SearchDirectTarget(
        kind: SearchDirectKind.live,
        value: live.group(1)!,
        label: '直达直播间 · ${live.group(1)}',
      );
    }
    final ss = RegExp(r'(?<![0-9A-Za-z])(ss|ep)(\d+)', caseSensitive: false)
        .firstMatch(text);
    if (ss != null) {
      final value = '${ss.group(1)!.toLowerCase()}${ss.group(2)}';
      return SearchDirectTarget(
        kind: SearchDirectKind.bangumi,
        value: value,
        label: '直达番剧 · ${value.toUpperCase()}',
      );
    }
    final uid = RegExp(r'uid\s*[:：]\s*(\d+)', caseSensitive: false)
        .firstMatch(text);
    if (uid != null) {
      return SearchDirectTarget(
        kind: SearchDirectKind.user,
        value: uid.group(1)!,
        label: '直达 UP 主 · UID ${uid.group(1)}',
      );
    }
    if (RegExp(r'(^|//|\.)b23\.tv/', caseSensitive: false).hasMatch(text)) {
      final url = text.startsWith('http') ? text : 'https://$text';
      return SearchDirectTarget(
        kind: SearchDirectKind.shortLink,
        value: url,
        label: '直达短链 · ${text.replaceFirst(RegExp(r'^https?://'), '')}',
      );
    }
    return null;
  }
}
