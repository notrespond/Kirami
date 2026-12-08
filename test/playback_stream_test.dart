import 'package:bilipure/models/playback_stream.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _payload({List<dynamic>? supportFormats}) => {
  'quality': 80,
  'accept_quality': [80, 64],
  'accept_description': ['高清 1080P', '高清 720P'],
  'support_formats': ?supportFormats,
  'dash': {
    'video': [
      {
        'id': 80,
        'baseUrl': 'https://example.com/video.m4s',
        'width': 1920,
        'height': 1080,
        'frameRate': '29.97',
        'codecs': 'avc1.640028',
      },
    ],
    'audio': [
      {'id': 30280, 'baseUrl': 'https://example.com/audio.m4s'},
    ],
  },
};

void main() {
  test('prefers upos and regular CDN mirrors over PCDN', () {
    expect(
      pickPreferredCdnUrl([
        'https://xy1.mcdn.bilivideo.cn/video.m4s',
        'https://upos-sz-mirrorcos.bilivideo.com/video.m4s',
        'https://cn-lnsy.bilivideo.com/video.m4s',
      ]),
      'https://upos-sz-mirrorcos.bilivideo.com/video.m4s',
    );
    expect(
      pickPreferredCdnUrl([
        'https://xy1.mcdn.bilivideo.cn/video.m4s',
        'https://x.edge.mountaintoys.cn/video.m4s',
        'https://cn-lnsy.bilivideo.com/video.m4s',
      ]),
      'https://cn-lnsy.bilivideo.com/video.m4s',
    );
    expect(
      pickPreferredCdnUrl([
        'https://xy1.mcdn.bilivideo.cn/video.m4s',
        'https://foo.szbdyd.com/video.m4s',
      ]),
      'https://xy1.mcdn.bilivideo.cn/video.m4s',
    );
  });

  test('dash streams expose the preferred mirror from backups', () {
    final video = DashVideoStream.fromJson({
      'id': 80,
      'baseUrl': 'https://xy1.mcdn.bilivideo.cn/video.m4s',
      'backupUrl': ['https://upos-sz-mirrorhw.bilivideo.com/video.m4s'],
    });
    expect(
      video.preferredUrl,
      'https://upos-sz-mirrorhw.bilivideo.com/video.m4s',
    );
  });
  test('parses support formats over fallback quality labels', () {
    final info = PlaybackStreamInfo.fromJson(
      _payload(
        supportFormats: [
          {
            'quality': 80,
            'display_desc': '1080P 高清',
            'superscript': '会员',
            'codecs_info': 'AVC 8bit',
          },
          {
            'quality': 64,
            'format': '720P 准高清',
            'codecs': ['HEVC', 'AVC'],
          },
          30280,
        ],
      ),
    );

    expect(info.qualities, hasLength(2));
    expect(info.qualities[0].qn, 80);
    expect(info.qualities[0].label, '1080P 高清');
    expect(info.qualities[0].superscript, '会员');
    expect(info.qualities[0].codecsInfo, 'AVC 8bit');
    expect(info.qualities[1].qn, 64);
    expect(info.qualities[1].label, '720P 准高清');
    expect(info.qualities[1].codecsInfo, 'HEVC / AVC');
    expect(info.videoFor(80)?.frameRate, '29.97');
  });

  test(
    'falls back to accept quality labels when support formats are absent',
    () {
      final info = PlaybackStreamInfo.fromJson(_payload());
      expect(info.qualities.map((option) => option.label), [
        '高清 1080P',
        '高清 720P',
      ]);
      expect(
        info.qualities.every((option) => option.codecsInfo.isEmpty),
        isTrue,
      );
    },
  );

  test('prefers HEVC then AVC over AV1 for the same quality', () {
    final info = PlaybackStreamInfo.fromJson({
      'quality': 120,
      'dash': {
        'video': [
          {
            'id': 120,
            'baseUrl': 'https://example.com/av1.m4s',
            'bandwidth': 9000000,
            'codecs': 'av01.0.12M.08',
          },
          {
            'id': 120,
            'baseUrl': 'https://example.com/avc.m4s',
            'bandwidth': 7000000,
            'codecs': 'avc1.640033',
          },
          {
            'id': 120,
            'baseUrl': 'https://example.com/hevc.m4s',
            'bandwidth': 5000000,
            'codecs': 'hev1.1.6.L150.90',
          },
        ],
        'audio': [
          {'id': 30280, 'baseUrl': 'https://example.com/audio.m4s'},
        ],
      },
    });

    expect(info.videoFor(120)?.baseUrl, 'https://example.com/hevc.m4s');
    expect(info.bestVideo.baseUrl, 'https://example.com/hevc.m4s');
  });

  test('uses AVC when HEVC is unavailable and AV1 is the last resort', () {
    final info = PlaybackStreamInfo.fromJson({
      'quality': 120,
      'dash': {
        'video': [
          {
            'id': 120,
            'baseUrl': 'https://example.com/av1.m4s',
            'codecs': 'av01.0.12M.08',
          },
          {
            'id': 120,
            'baseUrl': 'https://example.com/avc.m4s',
            'codecs': 'avc1.640033',
          },
        ],
        'audio': [
          {'id': 30280, 'baseUrl': 'https://example.com/audio.m4s'},
        ],
      },
    });

    expect(info.bestVideo.baseUrl, 'https://example.com/avc.m4s');
    final av1Only = PlaybackStreamInfo.fromJson({
      'quality': 120,
      'dash': {
        'video': [
          {
            'id': 120,
            'baseUrl': 'https://example.com/av1.m4s',
            'codecs': 'av01.0.12M.08',
          },
        ],
        'audio': [
          {'id': 30280, 'baseUrl': 'https://example.com/audio.m4s'},
        ],
      },
    });
    expect(av1Only.bestVideo.baseUrl, 'https://example.com/av1.m4s');
  });
}
