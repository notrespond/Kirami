import 'dart:io';

import 'package:bilipure/core/content/bili_content_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('real content feed, search and comments smoke', () async {
    final directory = await Directory.systemTemp.createTemp(
      'bilipure-content-smoke-',
    );
    final client = BiliDioClient(
      cookies: await CookieService.create(directory: directory),
    );
    final service = BiliContentService(client);
    try {
      await client.initialize();
      final feed = await service.homeFeed(freshIndex: 1);
      if (feed.items.isEmpty) throw StateError('推荐流为空');
      stdout.writeln(
        'feed: ${feed.items.length} items, first=${feed.items.first.bvid}',
      );
      final feed2 = await service.homeFeed(freshIndex: 2);
      stdout.writeln('feed page2: ${feed2.items.length} items');

      final videos = await service.searchVideos('动画', 1);
      if (videos.items.isEmpty) throw StateError('视频搜索为空');
      stdout.writeln(
        'search video: ${videos.items.length} items, first=${videos.items.first.bvid}',
      );
      final bangumi = await service.searchBangumi('动画', 1);
      if (bangumi.items.isEmpty) stdout.writeln('search bangumi: empty');
      stdout.writeln(
        'search bangumi: ${bangumi.items.length} items, first=${bangumi.items.first.title}',
      );
      final live = await service.searchLive('动画', 1);
      if (live.items.isEmpty) stdout.writeln('search live: empty');
      stdout.writeln(
        'search live: ${live.items.length} items, first=${live.items.first.title}',
      );

      final detail = await client.getData(
        '/x/web-interface/view',
        parameters: {'bvid': feed.items.first.bvid},
      );
      final aid = detail['aid'] as int;
      for (final mode in [3, 2]) {
        final comments = await service.comments(aid: aid, mode: mode);
        if (comments.comments.isEmpty) {
          throw StateError('评论为空（mode=$mode）');
        }
        stdout.writeln(
          'comments mode=$mode: ${comments.comments.length}/${comments.allCount}, next=${comments.nextOffset}',
        );
      }
      final comments = await service.comments(aid: aid, mode: 3);
      final withReplies = comments.comments.where((c) => c.replyCount > 0);
      if (withReplies.isNotEmpty) {
        final target = withReplies.first;
        final replies = await service.replies(aid: aid, root: target.rpid);
        stdout.writeln(
          'replies: root=${target.rpid} ${replies.replies.length}/${replies.count}',
        );
      } else {
        stdout.writeln('replies: no comment with replies on this page');
      }
    } finally {
      client.close();
      await directory.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
