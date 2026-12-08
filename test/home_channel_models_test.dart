import 'package:bilipure/models/bangumi_channel.dart';
import 'package:bilipure/models/home_channel.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home channels keep the requested labels and rids', () {
    expect(HomeChannel.recommend.label, '推荐');
    expect(HomeChannel.bangumi.label, '番剧');
    expect(HomeChannel.douga.rid, 1);
    expect(HomeChannel.game.rid, 4);
    expect(HomeChannel.tech.rid, 188);
    expect(HomeChannel.knowledge.rid, 36);
    expect(HomeChannel.music.rid, 3);
    expect(HomeChannel.life.rid, 160);
    expect(HomeChannel.film.rid, 181);
    expect(BangumiFilter.all.seasonTypes, [1, 4]);
    expect(BangumiFilter.bangumi.seasonTypes, [1]);
    expect(BangumiFilter.guochuang.seasonTypes, [4]);
  });

  test('region cards extract and normalise the UP avatar', () {
    final owner = VideoSummary.fromFeed({
      'bvid': 'BV1',
      'title': 'owner',
      'owner': {
        'mid': 7,
        'name': 'UP主',
        'face': '//i0.hdslb.com/face-owner.jpg',
      },
    });
    expect(owner.ownerAvatarUrl, 'https://i0.hdslb.com/face-owner.jpg');
    expect(owner.ownerName, 'UP主');
    expect(owner.ownerMid, 7);

    final ranking = VideoSummary.fromRegionRanking({
      'bvid': 'BV2',
      'title': 'ranking',
      'author': '排行榜UP',
      'mid': 9,
      'pic': 'http://i0.hdslb.com/cover.jpg',
      'author_face': 'http://i0.hdslb.com/face-author.jpg',
    });
    expect(ranking.ownerAvatarUrl, 'https://i0.hdslb.com/face-author.jpg');
    expect(ranking.ownerName, '排行榜UP');
    expect(ranking.ownerMid, 9);
    expect(ranking.coverUrl, 'https://i0.hdslb.com/cover.jpg');

    final search = VideoSummary.fromSearch({
      'bvid': 'BV3',
      'title': 'search',
      'author': '搜索UP',
      'upic': '//i0.hdslb.com/face-search.jpg',
    });
    expect(search.ownerAvatarUrl, 'https://i0.hdslb.com/face-search.jpg');

    final plain = VideoSummary.fromFeed({
      'bvid': 'BV4',
      'title': 'plain',
      'face': 'https://i0.hdslb.com/face-plain.jpg',
    });
    expect(plain.ownerAvatarUrl, 'https://i0.hdslb.com/face-plain.jpg');
  });

  test('season index keeps real score and only numeric play counts', () {
    final item = BangumiPosterItem.fromSeason({
      'season_id': 123,
      'season_type': 1,
      'title': 'Sample',
      'cover': '//i0.hdslb.com/cover.jpg',
      'index_show': '全12话',
      'score': '9.9',
      'order': '',
      'link': 'https://www.bilibili.com/bangumi/play/ss123',
    });
    expect(item.title, 'Sample');
    expect(item.coverUrl, 'https://i0.hdslb.com/cover.jpg');
    expect(item.scoreText, '9.9');
    expect(item.playCount, isNull);
    expect(item.categoryLabel, '番剧');
  });

  test('timeline items do not invent score or play count', () {
    final item = BangumiPosterItem.fromTimeline({
      'season_id': 456,
      'title': 'Timeline',
      'cover': 'http://i0.hdslb.com/timeline.jpg',
      'pub_index': '第8话',
      'plays': '-',
      'score': '9.9',
    }, seasonType: 4);
    expect(item.coverUrl, 'https://i0.hdslb.com/timeline.jpg');
    expect(item.episodesText, '第8话');
    expect(item.score, isNull);
    expect(item.playCount, isNull);
    expect(item.categoryLabel, '国创');
  });

  test('followed bangumi exposes progress and formal episode count', () {
    final item = FollowedBangumi.fromJson({
      'season_id': 789,
      'season_type': 1,
      'title': 'Followed',
      'cover': 'https://i0.hdslb.com/follow.jpg',
      'progress': '10',
      'formal_ep_count': 13,
      'total_count': 99,
      'url': 'https://www.bilibili.com/bangumi/play/ss789',
    });
    expect(item.progressText, '看到第10话 / 全13话');
    expect(item.totalEpisodes, 13);
    expect(item.categoryLabel, '番剧');

    final complete = FollowedBangumi.fromJson({
      'season_id': 790,
      'season_type': 1,
      'title': 'Followed',
      'progress': '看到第39话',
      'formal_ep_count': 39,
    });
    expect(complete.progressText, '看到第39话');
    final pv = FollowedBangumi.fromJson({
      'season_id': 791,
      'season_type': 1,
      'title': 'Followed',
      'progress': '看到正式PV 0:01',
    });
    expect(pv.progressText, '看到正式PV 0:01');
  });

  test('bangumi thumbnails request a real resized asset once', () {
    expect(
      bangumiThumbnail(
        'https://i0.hdslb.com/bfs/bangumi/cover.png',
        width: 480,
      ),
      'https://i0.hdslb.com/bfs/bangumi/cover.png@480w_640h.webp',
    );
    expect(
      bangumiThumbnail(
        'https://i0.hdslb.com/bfs/bangumi/cover.png@480w_640h.webp',
        width: 480,
      ),
      'https://i0.hdslb.com/bfs/bangumi/cover.png@480w_640h.webp',
    );
  });

  test('ranking video keeps the real source fields', () {
    final item = VideoSummary.fromRegionRanking({
      'bvid': 'BV1GJ411x7h7',
      'title': 'Ranking',
      'pic': 'http://i0.hdslb.com/rank.jpg',
      'author': 'Author',
      'play': 1234,
      'video_review': 56,
      'duration': '03:20',
      'typename': '动画',
      'create': '2026-11-13 12:00',
    });
    expect(item.bvid, 'BV1GJ411x7h7');
    expect(item.viewCount, 1234);
    expect(item.danmakuCount, 56);
    expect(item.durationText, '03:20');
    expect(item.publishedAt, DateTime(2026, 11, 13, 12));
  });
}
