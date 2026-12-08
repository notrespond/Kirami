/// Presentation-only cleanup for third-party VOD source names.
///
/// The stored `AnimeSource.name` and `AnimeSource.id` are never modified; the
/// full original is still available for tooltips and matching.
String formatSourceDisplayName(String raw) {
  final original = raw.trim();
  if (original.isEmpty) return original;

  var value = original.replaceAll(RegExp(r'\s+'), ' ');

  // A bare URL such as `www.jiujiudongman.com` becomes the site's brand label.
  final bareUrl = RegExp(
    r'^(?:https?://)?([a-z0-9-]+(?:\.[a-z0-9-]+)+)(?:/.*)?$',
    caseSensitive: false,
  ).firstMatch(value);
  if (bareUrl != null) {
    final labels = bareUrl.group(1)!.split('.');
    final first = labels.first.toLowerCase();
    value =
        labels.length >= 3 && const {'www', 'api', 'm', 'app'}.contains(first)
        ? labels[1]
        : labels.first;
  } else {
    value = value.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    value = value.replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
  }

  // Domains and English aliases in brackets are never part of the brand:
  // `樱花动漫官网 (dudulu.moe)` / `OmoFun (OmoFun)`.
  value = value.replaceAll(
    RegExp(
      r'\s*[\(（\[【]\s*(?:https?://)?(?:www\.)?[A-Za-z0-9][A-Za-z0-9 ._:/?=&-]*\s*[\)）\]】]',
    ),
    '',
  );

  // Common promotional suffixes, with or without a separating space.
  const suffixWords = [
    '动漫视频网',
    '影视网',
    '视频网',
    '动漫网',
    '官方网站',
    '官网入口',
    '官网',
    '官方站',
    '永久发布页',
    '发布页',
    '在线观看',
    '免费观看',
    '高清完整版',
  ];
  for (final word in suffixWords) {
    final suffix = RegExp('[\\s·|_\\-—]*${RegExp.escape(word)}\$');
    value = value.replaceFirst(suffix, '');
  }

  // Drop a trailing marketing segment only after a clear separator, so brand
  // names that merely contain words like 「视频」 stay intact.
  final trailing = RegExp(
    r'[\s·|_\-—]+(?:官网|官方网站|官方|在线观看|免费观看|高清|蓝光|完整版|全集|'
    r'资源站|影视网|视频网|动漫网|动漫视频网|永久|发布页|网址|入口|备用|镜像|'
    r'(?:https?://)?(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)+)\s*$',
    caseSensitive: false,
  );
  value = value.replaceFirst(trailing, '');

  value = value
      .replaceFirst(RegExp(r'^[\s·|_\-—]+'), '')
      .replaceFirst(RegExp(r'[\s·|_\-—]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  // A space-separated promotional subtitle after a short brand is not part of
  // the source name: 「番茄动漫 二次元的异世界之旅」 -> 「番茄动漫」.
  final segments = value.split(RegExp(r'\s+'));
  if (segments.length > 1) {
    final brand = segments.first;
    final subtitle = segments.skip(1).join(' ');
    if (brand.runes.length <= 12 && subtitle.runes.length >= 4) {
      value = brand;
    }
  }

  return value.isEmpty ? original : value;
}
