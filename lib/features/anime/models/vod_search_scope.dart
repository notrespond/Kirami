import '../../../core/content/content_text.dart';

/// Category scope for the third-party VOD source search.
enum VodSearchScope { animeOnly, filmTvOnly, all }

const _animeWhitelist = ['动漫', '番剧', '动画', '日漫', '国漫', '动漫电影', '剧场版'];

const _animeBlacklist = [
  '动作片',
  '喜剧片',
  '爱情片',
  '科幻片',
  '恐怖片',
  '剧情片',
  '连续剧',
  '国产剧',
  '欧美剧',
  '韩剧',
  '日剧',
  '短剧',
  '综艺',
  '伦理',
];

const _pureAnimeTerms = ['动漫', '动画', '番剧', '日漫', '国漫', '剧场版'];
const _filmTvTerms = [
  '电影',
  '电视剧',
  '连续剧',
  '国产剧',
  '欧美剧',
  '韩剧',
  '日剧',
  '短剧',
  '纪录片',
  '纪录',
  '综艺',
  '片',
];

/// Whether a MacCMS `type_name` / `vod_class` belongs to [scope].
///
/// `animeOnly` is a strict whitelist plus blacklist: a film category such as
/// 「动作片」 or a generic 「电影」 never leaks into the anime results, while
/// 「动漫电影」 is explicitly kept. Empty categories are left for the name
/// relevance guard because HTML sources carry no type metadata.
bool vodCategoryMatchesScope(String rawCategory, VodSearchScope scope) {
  if (scope == VodSearchScope.all) return true;
  final category = rawCategory.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (category.isEmpty) return true;
  if (scope == VodSearchScope.animeOnly) {
    if (_animeBlacklist.any(category.contains)) return false;
    return _animeWhitelist.any(category.contains);
  }
  if (_pureAnimeTerms.any(category.contains)) return false;
  return _filmTvTerms.any(category.contains);
}

/// Normalizes a title/keyword for relevance: strips `<em>` markup, lowercases,
/// and keeps only letters, digits and CJK/Kana/Hangul characters.
String normalizeVodText(String value) {
  final source = stripHtml(value).toLowerCase();
  final buffer = StringBuffer();
  for (final rune in source.runes) {
    if (_isWordRune(rune)) buffer.writeCharCode(rune);
  }
  return buffer.toString();
}

int vodEffectiveKeywordLength(String value) =>
    normalizeVodText(value).runes.length;

/// Drops CMS "latest titles" pollution. A result must share a substring or at
/// least 35% of the query's unique core characters.
bool isVodRelevant({
  required String name,
  required String keyword,
  double minOverlap = 0.35,
}) {
  final query = normalizeVodText(keyword);
  if (query.runes.length < 2) return false;
  final target = normalizeVodText(name);
  if (target.isEmpty) return false;
  if (target.contains(query)) return true;
  // A one-character target would allow near-arbitrary "latest release" noise.
  if (target.runes.length >= 2 && query.contains(target)) return true;
  final nameRunes = target.runes.map(String.fromCharCode).toSet();
  final queryRunes = query.runes.map(String.fromCharCode).toSet();
  if (queryRunes.isEmpty) return false;
  final overlap =
      queryRunes.where(nameRunes.contains).length / queryRunes.length;
  return overlap >= minOverlap;
}

bool _isWordRune(int rune) {
  if ((rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A)) {
    return true;
  }
  return (rune >= 0x3400 && rune <= 0x4DBF) || // CJK ext A
      (rune >= 0x4E00 && rune <= 0x9FFF) || // CJK unified
      (rune >= 0x3040 && rune <= 0x30FF) || // kana
      (rune >= 0xAC00 && rune <= 0xD7AF) || // hangul
      (rune >= 0xFF10 && rune <= 0xFF19) || // fullwidth digits
      (rune >= 0xFF21 && rune <= 0xFF3A) || // fullwidth A-Z
      (rune >= 0xFF41 && rune <= 0xFF5A); // fullwidth a-z
}
