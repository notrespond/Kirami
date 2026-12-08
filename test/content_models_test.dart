import 'package:bilipure/core/content/content_text.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes media URLs and strips search highlight HTML', () {
    expect(
      normalizeMediaUrl('//i0.hdslb.com/a.jpg'),
      'https://i0.hdslb.com/a.jpg',
    );
    expect(stripHtml('<em class="keyword">动画</em> &amp; 音乐'), '动画 & 音乐');
    expect(formatCount(12345), '1.2万');
    expect(formatSeconds(3720), '1:02:00');
    expect(formatSeconds(90), '01:30');
    expect(formatDateTime(DateTime(2026, 11, 12, 6, 15)), '2026-11-12 06:15');
  });

  test('parses feed and search video summaries', () {
    final feed = VideoSummary.fromFeed({
      'id': 117649472226840,
      'bvid': 'BV1GJ411x7h7',
      'title': '推荐视频',
      'pic': '//i0.hdslb.com/cover.jpg',
      'duration': 125,
      'owner': {'name': 'UP'},
      'stat': {'view': 12345, 'danmaku': 99},
    });
    expect(feed.bvid, 'BV1GJ411x7h7');
    expect(feed.aid, 117649472226840);
    expect(feed.coverUrl, 'https://i0.hdslb.com/cover.jpg');
    expect(feed.durationText, '02:05');
    expect(feed.viewCount, 12345);
    expect(feed.isPlayable, isTrue);

    // Live/OGV cards use a non-av `id`; it must not leak into aid.
    final live = VideoSummary.fromFeed({'id': 555, 'title': '直播'});
    expect(live.aid, 0);

    final search = VideoSummary.fromSearch({
      'bvid': '',
      'title': '<em>动画</em>',
      'pic': '//i0.hdslb.com/search.jpg',
      'author': '作者',
      'duration': '10:20',
      'play': '8888',
      'video_review': '66',
    });
    expect(search.title, '动画');
    expect(search.durationText, '10:20');
    expect(search.viewCount, 8888);
    expect(search.isPlayable, isFalse);
  });

  test('parses bangumi and live search items', () {
    final bangumi = BangumiSearchItem.fromJson({
      'season_id': 29358,
      'title': '<em>番剧</em>',
      'cover': 'http://i0.hdslb.com/bangumi.jpg',
      'index_show': '全 12 话',
      'areas': ['日本'],
      'styles': ['奇幻'],
      'media_score': {'score': 9.1},
    });
    expect(bangumi.seasonId, 29358);
    expect(bangumi.title, '番剧');
    expect(bangumi.score, 9.1);
    expect(bangumi.subtitle, contains('全 12 话'));

    final live = LiveSearchItem.fromJson({
      'roomid': 123,
      'title': '<em>直播</em>',
      'cover': '//i0.hdslb.com/live.jpg',
      'uname': '主播',
      'online': 4321,
      'area_name': '虚拟主播',
    });
    expect(live.roomId, 123);
    expect(live.title, '直播');
    expect(live.online, 4321);
    expect(live.areaName, '虚拟主播');
  });

  test('parses comments with emotes, pictures and preview replies', () {
    final comment = CommentItem.fromJson({
      'rpid': 1,
      'root': 0,
      'parent': 0,
      'like': 10,
      'rcount': 2,
      'ctime': 1700000000,
      'member': {
        'mid': 2,
        'uname': '用户',
        'avatar': '//i0.hdslb.com/avatar.jpg',
        'level_info': {'current_level': 6},
        'vip': {'vipStatus': 1},
      },
      'up_action': {'like': true},
      'reply_control': {
        'is_up_top': true,
        'time_desc': '2小时前发布',
        'location': 'IP属地：上海',
      },
      'content': {
        'message': '你好[doge]',
        'emote': {
          '[doge]': {
            'url': '//i0.hdslb.com/doge.png',
            'meta': {
              'size': [20, 20],
            },
          },
        },
        'pictures': [
          {
            'img_src': '//i0.hdslb.com/p.jpg',
            'img_width': 100,
            'img_height': 80,
          },
        ],
      },
      'replies': [
        {
          'rpid': 3,
          'root': 1,
          'ctime': 1700000001,
          'member': {'uname': '回复者'},
          'content': {'message': '回复'},
        },
      ],
    });
    expect(comment.uname, '用户');
    expect(comment.avatarUrl, 'https://i0.hdslb.com/avatar.jpg');
    expect(comment.emotes.single.key, '[doge]');
    expect(comment.emotes.single.width, 20);
    expect(comment.pictures.single.url, 'https://i0.hdslb.com/p.jpg');
    expect(comment.previewReplies.single.uname, '回复者');
    expect(comment.likeCount, 10);
    expect(comment.replyCount, 2);
    expect(comment.memberLevel, 6);
    expect(comment.isVip, isTrue);
    expect(comment.upLiked, isTrue);
    expect(comment.pinned, isTrue);
    expect(comment.timeLabel, '2小时前发布');
    expect(comment.location, 'IP属地：上海');
  });

  test('parses video detail owner, publish time and category', () {
    final video = VideoDetail.fromJson({
      'aid': 1,
      'bvid': 'BV1GJ411x7h7',
      'title': '详情视频',
      'tid': 21,
      'cid': 100,
      'pubdate': 1700000000,
      'tname': '日常',
      'owner': {
        'mid': 12345,
        'name': 'UP 主',
        'face': '//i0.hdslb.com/face.jpg',
      },
      'stat': {'view': 100, 'danmaku': 20},
      'pages': [
        {'cid': 100, 'page': 1, 'part': '正片', 'duration': 60},
      ],
    });
    expect(video.ownerMid, 12345);
    expect(video.categoryName, '日常');
    expect(video.publishedAt?.millisecondsSinceEpoch, 1700000000000);
  });

  test('computes reply pagination', () {
    const page = CommentRepliesPage(replies: [], page: 1, size: 10, count: 25);
    expect(page.hasMore, isTrue);
    const done = CommentRepliesPage(replies: [], page: 3, size: 10, count: 25);
    expect(done.hasMore, isFalse);
  });
}
