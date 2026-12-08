import 'package:bilipure/features/anime/models/vod_search_scope.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('animeOnly keeps only anime categories', () {
    expect(vodCategoryMatchesScope('动漫', VodSearchScope.animeOnly), isTrue);
    expect(vodCategoryMatchesScope('番剧', VodSearchScope.animeOnly), isTrue);
    expect(vodCategoryMatchesScope('日漫', VodSearchScope.animeOnly), isTrue);
    expect(vodCategoryMatchesScope('动漫电影', VodSearchScope.animeOnly), isTrue);
    expect(vodCategoryMatchesScope(' 国产动漫 ', VodSearchScope.animeOnly), isTrue);
    expect(vodCategoryMatchesScope('动作片', VodSearchScope.animeOnly), isFalse);
    expect(vodCategoryMatchesScope('科幻片', VodSearchScope.animeOnly), isFalse);
    expect(vodCategoryMatchesScope('国产剧', VodSearchScope.animeOnly), isFalse);
    expect(vodCategoryMatchesScope('综艺', VodSearchScope.animeOnly), isFalse);
    expect(vodCategoryMatchesScope('电影', VodSearchScope.animeOnly), isFalse);
    // Empty categories are left for the title relevance guard.
    expect(vodCategoryMatchesScope('', VodSearchScope.animeOnly), isTrue);
  });

  test('filmTvOnly excludes pure anime but keeps film and TV categories', () {
    expect(vodCategoryMatchesScope('电影', VodSearchScope.filmTvOnly), isTrue);
    expect(vodCategoryMatchesScope('动作片', VodSearchScope.filmTvOnly), isTrue);
    expect(vodCategoryMatchesScope('国产剧', VodSearchScope.filmTvOnly), isTrue);
    expect(vodCategoryMatchesScope('纪录片', VodSearchScope.filmTvOnly), isTrue);
    expect(vodCategoryMatchesScope('综艺', VodSearchScope.filmTvOnly), isTrue);
    expect(vodCategoryMatchesScope('动漫', VodSearchScope.filmTvOnly), isFalse);
    expect(vodCategoryMatchesScope('动漫电影', VodSearchScope.filmTvOnly), isFalse);
    expect(vodCategoryMatchesScope('动画片', VodSearchScope.filmTvOnly), isFalse);
    expect(vodCategoryMatchesScope('', VodSearchScope.filmTvOnly), isTrue);
  });

  test('all keeps every category', () {
    for (final category in ['动漫', '电影', '动作片', '综艺', '', '乱码']) {
      expect(vodCategoryMatchesScope(category, VodSearchScope.all), isTrue);
    }
  });

  test('normalizeVodText strips markup, case and punctuation', () {
    expect(normalizeVodText('<em class="keyword">进击的巨人</em>'), '进击的巨人');
    expect(normalizeVodText('  Attack on Titan  '), 'attackontitan');
    expect(normalizeVodText('【鬼灭之刃】· 无限列车！'), '鬼灭之刃无限列车');
    expect(normalizeVodText('１２３ＡＢＣ'), '１２３ａｂｃ');
    expect(vodEffectiveKeywordLength(' 进击的巨人 '), 5);
    expect(vodEffectiveKeywordLength('！？·'), 0);
  });

  test('isVodRelevant drops latest-release noise', () {
    expect(isVodRelevant(name: '进击的巨人 最终季', keyword: '进击的巨人'), isTrue);
    expect(isVodRelevant(name: '<em>进击的巨人</em>', keyword: '进击的巨人'), isTrue);
    expect(isVodRelevant(name: '进击的巨人', keyword: '进击的巨人 最终季'), isTrue);
    expect(isVodRelevant(name: '鬼灭之刃 无限列车', keyword: '鬼灭之刃'), isTrue);
    expect(isVodRelevant(name: '进巨人', keyword: '进击的巨人'), isTrue);
    expect(isVodRelevant(name: '海贼王', keyword: '进击的巨人'), isFalse);
    expect(isVodRelevant(name: '鬼', keyword: '鬼灭之刃'), isFalse);
    expect(isVodRelevant(name: 'x', keyword: 'a'), isFalse);
    expect(isVodRelevant(name: '', keyword: '动画'), isFalse);
  });
}
