import 'dart:convert';
import 'dart:io';

import 'package:bilipure/features/anime/danmaku/anime_danmaku_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late String base;
  var enabled = true;
  var searchCalls = 0;
  var lastQuery = '';

  setUp(() async {
    enabled = true;
    searchCalls = 0;
    lastQuery = '';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      if (path == '/health') {
        await _json(response, {'enabled': enabled});
      } else if (path == '/search') {
        searchCalls++;
        lastQuery = request.uri.query;
        await _json(response, {
          'enabled': true,
          'animes': [
            {
              'animeTitle': '完全无关的番',
              'episodes': [
                {'episodeId': 99, 'episodeTitle': '第1话'},
              ],
            },
            {
              'animeTitle': '测试番',
              'episodes': [
                {'episodeId': 9, 'episodeTitle': '第1话'},
                {'episodeId': 10, 'episodeTitle': '第2话'},
              ],
            },
          ],
        });
      } else if (path == '/comment/9') {
        await _json(response, {
          'enabled': true,
          'comments': [
            {'cid': 1, 'p': '2.0,1,16777215,u', 'm': '第二条'},
            {'cid': 2, 'p': '1.0,1,16777215,u', 'm': '第一条'},
          ],
        });
      } else {
        response.statusCode = HttpStatus.notFound;
        await response.close();
      }
    });
  });

  tearDown(() => server.close(force: true));

  test('searches by title/episode and parses comments', () async {
    final provider = DandanplayDanmakuProvider(baseUrl: base);
    final comments = await provider.load(
      const AnimeDanmakuQuery(
        title: '测试番',
        episodeTitle: '第1话',
        episodeIndex: 0,
        routeEpisodeCount: 2,
      ),
    );
    expect(comments?.map((comment) => comment.text), ['第一条', '第二条']);
    expect(searchCalls, 1);
    expect(lastQuery, contains('episode=1'));
    expect(lastQuery, contains('title='));
  });

  test('skips silently when the proxy is disabled', () async {
    enabled = false;
    final provider = DandanplayDanmakuProvider(baseUrl: base);
    final comments = await provider.load(
      const AnimeDanmakuQuery(
        title: '测试番',
        episodeTitle: '第1话',
        episodeIndex: 0,
        routeEpisodeCount: 2,
      ),
    );
    expect(comments, isNull);
    expect(searchCalls, 0);
  });
}

Future<void> _json(HttpResponse response, Object body) async {
  response.headers.contentType = ContentType.json;
  response.write(jsonEncode(body));
  await response.close();
}
