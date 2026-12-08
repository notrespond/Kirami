import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_pgc_playback_service.dart';
import 'package:bilipure/features/anime/metadata/pili_bili_pgc_adapter.dart';
import 'package:bilipure/features/anime/models/pgc_models.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PGC season adapter', () {
    test('separates extras and parses episode identity', () {
      final season = parsePgcSeason(324706, {
        'type': 1,
        'season_id': 324706,
        'season_title': '好奇心俱乐部（僅限港澳台地區）（中配）',
        'cover': '//i0.hdslb.com/cover.jpg',
        'evaluate': '<p>第一段<br>第二段</p>',
        'areas': [
          {'name': '日本'},
        ],
        'rating': {'score': 8.6},
        'publish': {'is_finish': 1, 'pub_time_show': '2026-10-30'},
        'rights': {'is_preview': 0},
        'episodes': [
          {
            'ep_id': 1001,
            'id': 1001,
            'aid': 2001,
            'bvid': 'BV1xx',
            'cid': 3001,
            'title': '1',
            'show_title': '第1话 开端',
            'long_title': '开端',
            'duration': 481000,
            'badge': '',
            'section_type': 0,
            'status': 2,
          },
          {
            'ep_id': 1002,
            'id': 1002,
            'cid': 3002,
            'title': 'PV',
            'show_title': 'PV',
            'duration': 60000,
            'badge': '预告',
            'section_type': 0,
          },
          {
            'ep_id': 1003,
            'id': 1003,
            'cid': 3003,
            'title': '2',
            'show_title': '第2话 继续',
            'duration': 482000,
            'badge': '会员',
            'section_type': 0,
            'status': 13,
          },
        ],
        'section': [
          {
            'title': '花絮',
            'type': 2,
            'episodes': [
              {
                'ep_id': 1100,
                'cid': 3100,
                'title': '花絮1',
                'show_title': '花絮1',
                'section_type': 2,
                'duration': 30000,
              },
            ],
          },
        ],
      });

      expect(season.title, '好奇心俱乐部（僅限港澳台地區）（中配）');
      expect(season.year, '2026');
      expect(season.score, 8.6);
      expect(season.isMovie, isFalse);
      expect(season.episodes, hasLength(2));
      expect(season.episodes.first.epId, 1001);
      expect(season.episodes.first.cid, 3001);
      expect(season.episodes.first.bvid, 'BV1xx');
      expect(season.episodes.first.number, 1);
      expect(season.episodes[1].number, 2);
      expect(season.episodes[1].isVip, isTrue);
      expect(season.extraSections, hasLength(2));
      expect(
        season.extraSections
            .expand((section) => section.episodes)
            .map((episode) => episode.epId),
        containsAll([1002, 1100]),
      );
      expect(
        season.episodes.map((episode) => episode.epId),
        isNot(contains(1002)),
      );
    });

    test('marks single-episode documentaries as movies', () {
      final season = parsePgcSeason(41480, {
        'type': 3,
        'season_title': '纪录片',
        'episodes': [
          {
            'ep_id': 477183,
            'cid': 580023862,
            'title': '1',
            'show_title': '1',
            'duration': 3086000,
            'badge': '会员',
          },
        ],
        'rights': {'is_preview': 1},
        'payment': {'tip': '大会员专享'},
      });

      expect(season.isMovie, isTrue);
      expect(season.isPreview, isTrue);
      expect(season.paymentTip, '大会员专享');
      expect(season.episodes.single.isVip, isTrue);
    });
  });

  group('PGC playurl parsing', () {
    test('parses DASH and marks preview clips unplayable', () {
      final info = parsePgcPlaybackInfo(
        epId: 7332806,
        requestedQn: 80,
        videoInfo: _videoInfo(isPreview: 1),
      );

      expect(info.actualQn, 32);
      expect(info.duration, const Duration(milliseconds: 481556));
      expect(info.stream, isNotNull);
      expect(info.stream!.videos, hasLength(1));
      expect(info.stream!.audios, hasLength(1));
      expect(info.qualities.single.qn, 32);
      expect(info.isPreview, isTrue);
      expect(info.playable, isFalse);
    });

    test('parses a free DASH episode as playable', () {
      final info = parsePgcPlaybackInfo(
        epId: 7332806,
        requestedQn: 80,
        videoInfo: _videoInfo(isPreview: 0),
      );

      expect(info.playable, isTrue);
      expect(info.stream!.bestVideo.baseUrl, contains('.m4s'));
      expect(info.stream!.bestAudio.baseUrl, contains('.m4s'));
    });

    test('maps a region error to a typed exception', () async {
      final service = BiliPgcPlaybackService(
        _FakeBiliClient(error: const BiliApiException(-10403, '抱歉您所在地区不可观看！')),
      );

      await expectLater(
        service.fetchPlayUrl(epId: 477183),
        throwsA(
          isA<PgcPlaybackException>()
              .having((error) => error.code, 'code', -10403)
              .having((error) => error.isRegionRestricted, 'region', isTrue),
        ),
      );
    });
  });
}

Map<String, dynamic> _videoInfo({required int isPreview}) => {
  'is_preview': isPreview,
  'quality': 32,
  'timelength': 481556,
  'accept_quality': [32],
  'accept_description': ['清晰 480P'],
  'support_formats': [
    {'quality': 32, 'display_desc': '清晰 480P', 'format': 'flv480'},
  ],
  'dash': {
    'duration': 481,
    'video': [
      {
        'id': 32,
        'baseUrl': 'https://upos.example/video.m4s',
        'backupUrl': const <String>[],
        'bandwidth': 330070,
        'width': 852,
        'height': 480,
        'frameRate': '25.000',
        'codecs': 'avc1.64001F',
      },
    ],
    'audio': [
      {
        'id': 30216,
        'baseUrl': 'https://upos.example/audio.m4s',
        'backupUrl': const <String>[],
        'bandwidth': 65688,
        'codecs': 'mp4a.40.2',
      },
    ],
  },
};

class _FakeBiliClient extends BiliDioClient {
  _FakeBiliClient({required this.error})
    : super(cookies: CookieService(CookieJar()));

  final Object error;

  @override
  Future<Map<String, dynamic>> getEnvelope(
    String path, {
    Map<String, Object?> parameters = const {},
    bool wbi = false,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    throw error;
  }
}
