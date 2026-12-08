import 'package:bilipure/models/global_search.dart';
import 'package:bilipure/models/search_items.dart' hide SearchTab;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'media items keep films with season id or play URL even without eps',
    () {
      final bySeason = BangumiSearchItem.fromJson({
        'season_id': 42,
        'title': '<em>某电影</em>',
        'eps': null,
      });
      expect(bySeason.hasPlayableTarget, isTrue);
      expect(bySeason.episodes, isEmpty);
      expect(bySeason.title, '某电影');
      expect(bySeason.desc, isEmpty);

      final bySs = BangumiSearchItem.fromJson({
        'title': '影视乙',
        'url': 'https://www.bilibili.com/bangumi/play/ss123',
        'eps': [],
      });
      expect(bySs.hasPlayableTarget, isTrue);
      expect(bySs.episodes, isEmpty);

      final byEp = BangumiSearchItem.fromJson({
        'title': '影视丙',
        'url': 'https://www.bilibili.com/bangumi/play/ep456',
      });
      expect(byEp.hasPlayableTarget, isTrue);

      final noTarget = BangumiSearchItem.fromJson({
        'title': '无目标',
        'season_id': 0,
        'url': 'https://www.bilibili.com/bangumi/media/md999',
        'eps': null,
      });
      expect(noTarget.hasPlayableTarget, isFalse);

      final desc = BangumiSearchItem.fromJson({
        'season_id': 1,
        'desc': '<p>简介&nbsp;文本</p>',
      });
      expect(desc.desc, '简介 文本');
    },
  );

  test('default scope follows the shell context', () {
    expect(defaultSearchScopeFor('/anime'), SearchScope.bangumi);
    expect(defaultSearchScopeFor('/anime/123'), SearchScope.bangumi);
    expect(defaultSearchScopeFor('/bangumi'), SearchScope.bangumi);
    expect(defaultSearchScopeFor('/live'), SearchScope.live);
    expect(defaultSearchScopeFor('/live/123'), SearchScope.live);
    expect(defaultSearchScopeFor('/'), SearchScope.all);
    expect(defaultSearchScopeFor('/vip'), SearchScope.all);
  });

  test('scope and tab labels stay stable', () {
    expect(SearchScope.all.label, '全部');
    expect(SearchScope.bangumi.label, '番剧');
    expect(SearchScope.ft.label, '影视');
    expect(SearchScope.vod.label, '片源');
    expect(SearchScope.live.label, '直播');
    expect(SearchTab.all.label, '综合');
    expect(SearchTab.video.label, '视频');
    expect(SearchTab.bangumi.label, '番剧');
    expect(SearchTab.ft.label, '影视');
    expect(SearchTab.vod.label, '片源直搜');
    expect(SearchTab.live.label, '直播');
    expect(SearchTab.up.label, 'UP主');
  });
}
