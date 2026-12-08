import 'dart:convert';

import 'package:bilipure/models/dynamic_item.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _base({
  required String type,
  Map<String, dynamic>? moduleDynamic,
  Map<String, dynamic>? moduleStat,
  Map<String, dynamic>? basic,
}) => {
  'id_str': 'dyn-1',
  'type': type,
  'basic': basic ?? {'comment_type': 17, 'comment_id_str': '555'},
  'modules': {
    'module_author': {
      'mid': 1,
      'name': 'UP',
      'face': '//i0.hdslb.com/face.jpg',
      'pub_time': '刚刚',
    },
    'module_dynamic': moduleDynamic ?? const {},
    'module_stat': moduleStat ?? const {},
  },
};

void main() {
  test('parses draw/opus images, summary fallback and comment parameters', () {
    final item = DynamicItem.fromJson(
      _base(
        type: 'DYNAMIC_TYPE_DRAW',
        basic: {'comment_type': 11, 'comment_id_str': '777'},
        moduleStat: {
          'forward': {'count': 12},
          'comment': {'count': 34},
          'like': {'count': 56, 'status': 1},
        },
        moduleDynamic: {
          'major': {
            'type': 'MAJOR_TYPE_DRAW',
            'draw': {
              'items': [
                for (var i = 0; i < 9; i++)
                  {'src': 'https://i0.hdslb.com/p$i.jpg'},
              ],
            },
            'opus': {
              'title': '图文标题',
              'summary': {'text': '图文正文'},
              'pics': [
                {'url': 'https://i0.hdslb.com/extra.jpg'},
              ],
            },
          },
        },
      ),
    );

    expect(item.text, '图文正文');
    expect(item.title, '图文标题');
    expect(item.images, hasLength(9));
    expect(item.images.first, 'https://i0.hdslb.com/p0.jpg');
    expect(item.commentType, 11);
    expect(item.commentOid, '777');
    expect(item.forwardCount, 12);
    expect(item.commentCount, 34);
    expect(item.likeCount, 56);
    expect(item.liked, isTrue);
  });

  test('parses forward originals with author, text and video', () {
    final item = DynamicItem.fromJson(
      _base(
          type: 'DYNAMIC_TYPE_FORWARD',
          moduleDynamic: {
            'desc': {'text': '转发附言'},
          },
          moduleStat: {
            'comment': {'count': 2},
          },
          basic: {'comment_type': 17, 'comment_id_str': '888'},
        )
        ..['orig'] = {
          'id_str': 'orig-1',
          'type': 'DYNAMIC_TYPE_AV',
          'modules': {
            'module_author': {'mid': 2, 'name': '原作者'},
            'module_dynamic': {
              'major': {
                'archive': {
                  'bvid': 'BV1xx411c7mD',
                  'title': '原视频',
                  'cover': '//i0.hdslb.com/cover.jpg',
                },
              },
            },
          },
        },
    );

    expect(item.text, '转发附言');
    expect(item.original, isNotNull);
    expect(item.original!.author.name, '原作者');
    expect(item.original!.bvid, 'BV1xx411c7mD');
    expect(item.originalText, contains('原视频'));
  });

  test('parses live_rcmd JSON and common fallback cards', () {
    final live = DynamicItem.fromJson(
      _base(
        type: 'DYNAMIC_TYPE_LIVE_RCMD',
        moduleDynamic: {
          'major': {
            'live_rcmd': {
              'content': jsonEncode({
                'live_play_info': {
                  'room_id': 12345,
                  'title': '直播标题',
                  'cover': '//i0.hdslb.com/live.jpg',
                  'area_name': '游戏分区',
                },
              }),
            },
          },
        },
      ),
    );
    expect(live.isLive, isTrue);
    expect(live.roomId, 12345);
    expect(live.title, '直播标题');
    expect(live.areaName, '游戏分区');
    expect(live.coverUrl, 'https://i0.hdslb.com/live.jpg');

    final common = DynamicItem.fromJson(
      _base(
        type: 'DYNAMIC_TYPE_UNKNOWN',
        moduleDynamic: {
          'major': {
            'type': 'MAJOR_TYPE_COMMON',
            'common': {
              'title': '通用标题',
              'desc': '通用摘要',
              'cover': '//i0.hdslb.com/common.jpg',
            },
          },
        },
      ),
    );
    expect(common.title, '通用标题');
    expect(common.text, '通用摘要');
    expect(common.coverUrl, 'https://i0.hdslb.com/common.jpg');
  });
}
