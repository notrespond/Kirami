import 'dart:convert';
import 'dart:ui' show Color;

import 'package:archive/archive.dart';
import 'package:bilipure/core/player/danmaku_parser.dart';
import 'package:bilipure/core/player/video_link.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:flutter_test/flutter_test.dart';

const _xml =
    '<?xml version="1.0" encoding="UTF-8"?><i>'
    '<d p="5.50,1,25,16777215,0,0,1,1">later</d>'
    '<d p="1.20,5,25,65280,0,0,1,2">top</d>'
    '<d p="2.00,4,25,255,0,0,1,3">bottom</d>'
    '<d p="3.00,7,25,0,0,0,1,4">special</d>'
    '<d p="0.80,6,25,16711680,0,0,1,5">reverse</d>'
    '</i>';

void main() {
  group('danmaku', () {
    test('parses plain XML, maps modes, sorts and skips special', () {
      final comments = parseDanmakuXml(_xml);
      expect(comments, hasLength(4));
      expect(comments.map((e) => e.text), [
        'reverse',
        'top',
        'bottom',
        'later',
      ]);
      expect(comments[1].mode, DanmakuCommentMode.top);
      expect(comments[2].mode, DanmakuCommentMode.bottom);
      expect(comments[0].mode, DanmakuCommentMode.scroll);
      expect(comments[0].color, const Color(0xFFFF0000));
      expect(comments[3].time, const Duration(milliseconds: 5500));
      expect(comments[0].uidHash, '1');
      expect(comments[0].dmid, '5');
      expect(comments[0].sentAt, isNotNull);
    });

    test('decodes raw deflate and zlib payloads', () {
      final zlib = ZLibEncoder().encodeBytes(utf8.encode(_xml));
      final raw = zlib.sublist(2, zlib.length - 4);
      expect(parseDanmakuXml(decodeDanmakuPayload(raw)), hasLength(4));
      expect(parseDanmakuXml(decodeDanmakuPayload(zlib)), hasLength(4));
      expect(
        parseDanmakuXml(decodeDanmakuPayload(utf8.encode(_xml))),
        hasLength(4),
      );
    });

    test('rejects empty payload', () {
      expect(() => decodeDanmakuPayload(const []), throwsFormatException);
    });

    test('parses protobuf segmented danmaku including idStr', () {
      final elem = <int>[
        ..._protoVarint(1 << 3),
        ..._protoVarint(9001),
        ..._protoVarint(2 << 3),
        ..._protoVarint(4200),
        ..._protoVarint(3 << 3),
        ..._protoVarint(1),
        ..._protoVarint(4 << 3),
        ..._protoVarint(25),
        ..._protoVarint(5 << 3),
        ..._protoVarint(0xFF0000),
        ..._protoBytes(6, utf8.encode('cafebabe')),
        ..._protoBytes(7, utf8.encode('protobuf 弹幕')),
        ..._protoVarint(8 << 3),
        ..._protoVarint(1700000000),
      ];
      final payload = _protoBytes(1, elem);
      final comments = parseDanmakuSegments(payload);
      expect(comments, hasLength(1));
      final comment = comments.single;
      expect(comment.text, 'protobuf 弹幕');
      expect(comment.time, const Duration(milliseconds: 4200));
      expect(comment.mode, DanmakuCommentMode.scroll);
      expect(comment.color, const Color(0xFFFF0000));
      expect(comment.uidHash, 'cafebabe');
      expect(comment.dmid, '9001');
      expect(comment.sentAt?.millisecondsSinceEpoch, 1700000000000);
    });

    test('skips unknown protobuf fields and rejects truncation', () {
      final elem = <int>[
        ..._protoVarint(3 << 3),
        ..._protoVarint(5),
        ..._protoBytes(7, utf8.encode('top')),
        ..._protoVarint(13 << 3),
        ..._protoVarint(1),
      ];
      final comments = parseDanmakuSegments(_protoBytes(1, elem));
      expect(comments.single.mode, DanmakuCommentMode.top);
      expect(
        () => parseDanmakuSegments([0x0A, 0x05, 0x01]),
        throwsFormatException,
      );
    });
  });

  group('video link', () {
    test('accepts BV id, URLs and share text', () {
      expect(extractBvid('BV1GJ411x7h7'), 'BV1GJ411x7h7');
      expect(
        extractBvid('https://www.bilibili.com/video/BV1GJ411x7h7/?p=1'),
        'BV1GJ411x7h7',
      );
      expect(
        extractBvid('看看这个 https://b23.tv/abc BV1GJ411x7h7 很有趣'),
        'BV1GJ411x7h7',
      );
    });

    test('rejects text without a video id', () {
      expect(extractBvid('动画 & 音乐'), isNull);
      expect(extractBvid(''), isNull);
    });
  });

  group('models', () {
    test('parses video detail including pages', () {
      final detail = VideoDetail.fromJson({
        'aid': 123,
        'bvid': 'BV1GJ411x7h7',
        'title': '测试视频',
        'tid': 1,
        'cid': 456,
        'duration': 90,
        'pic': 'https://example.com/cover.jpg',
        'desc': '简介',
        'owner': {'name': 'UP', 'face': 'https://example.com/face.jpg'},
        'stat': {'view': 12000, 'danmaku': 345},
        'pages': [
          {'cid': 456, 'page': 1, 'part': 'P1', 'duration': 90},
        ],
      });
      expect(detail.aid, 123);
      expect(detail.tid, 1);
      expect(detail.cid, 456);
      expect(detail.ownerName, 'UP');
      expect(detail.viewCount, 12000);
      expect(detail.pages.single.part, 'P1');
      expect(detail.duration, const Duration(seconds: 90));
    });

    test('parses DASH qualities and picks tracks', () {
      final info = PlaybackStreamInfo.fromJson({
        'quality': 64,
        'accept_quality': [120, 80, 64],
        'accept_description': ['4K', '1080P', '720P'],
        'dash': {
          'video': [
            {
              'id': 64,
              'base_url': 'https://example.com/v64',
              'backup_url': ['https://example.com/v64b'],
              'bandwidth': 1000,
              'width': 1280,
              'height': 720,
            },
            {
              'id': 80,
              'baseUrl': 'https://example.com/v80',
              'bandwidth': 2000,
              'width': 1920,
              'height': 1080,
            },
          ],
          'audio': [
            {
              'id': 30216,
              'base_url': 'https://example.com/a1',
              'bandwidth': 64000,
            },
            {
              'id': 30280,
              'base_url': 'https://example.com/a2',
              'bandwidth': 128000,
            },
          ],
        },
      });
      expect(info.qualities.map((e) => e.label), ['4K', '1080P', '720P']);
      expect(info.videoFor(64)?.backupUrls, ['https://example.com/v64b']);
      expect(info.bestVideo.id, 80);
      expect(info.bestAudio.id, 30280);
      expect(info.bestVideo.baseUrl, 'https://example.com/v80');
    });

    test('rejects playurl without DASH tracks', () {
      expect(
        () => PlaybackStreamInfo.fromJson({'quality': 64}),
        throwsFormatException,
      );
    });
  });
}

List<int> _protoVarint(int value) {
  final bytes = <int>[];
  var current = value;
  do {
    var byte = current & 0x7F;
    current >>= 7;
    if (current > 0) byte |= 0x80;
    bytes.add(byte);
  } while (current > 0);
  return bytes;
}

List<int> _protoBytes(int field, List<int> value) => [
  ..._protoVarint((field << 3) | 2),
  ..._protoVarint(value.length),
  ...value,
];
