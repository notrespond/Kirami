final _bvid = RegExp(r'BV[0-9A-Za-z]{10}');

/// Accepts a bare BV id, a Bilibili video URL, or text containing one.
String? extractBvid(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri != null && uri.hasAuthority && uri.host.endsWith('bilibili.com')) {
    final segments = uri.pathSegments;
    final index = segments.indexOf('video');
    if (index >= 0 && index + 1 < segments.length) {
      final candidate = segments[index + 1];
      if (_bvid.hasMatch(candidate)) return candidate;
    }
  }
  return _bvid.firstMatch(text)?.group(0);
}
