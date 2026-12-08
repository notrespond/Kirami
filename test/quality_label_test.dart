import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';

PlaybackStreamInfo _stream({
  required List<(int, String, int, int)> videos,
  List<(String, String, int, int)> audios = const [
    ('https://example.com/a.m4s', 'mp4a.40.2', 128000, 30280),
  ],
}) => PlaybackStreamInfo(
  quality: videos.first.$1,
  qualities: [
    for (final (qn, _, _, _) in videos) QualityOption(qn: qn, label: 'qn$qn'),
  ],
  videos: [
    for (final (qn, fps, bandwidth, _) in videos)
      DashVideoStream(
        id: qn,
        baseUrl: 'https://example.com/$qn.m4s',
        backupUrls: const [],
        bandwidth: bandwidth,
        width: 1920,
        height: 1080,
        frameRate: fps,
        codecs: 'avc1.640028',
      ),
  ],
  audios: [
    for (final (url, codecs, bandwidth, id) in audios)
      DashAudioStream(
        id: id,
        baseUrl: url,
        backupUrls: const [],
        bandwidth: bandwidth,
        codecs: codecs,
      ),
  ],
);

void main() {
  test('quality labels add frame rate only when the stream is high FPS', () {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(() {
      session.dispose();
      client.close();
    });
    session.stream = _stream(
      videos: [
        (120, '60', 9000000, 0),
        (116, '60', 6000000, 0),
        (112, '30', 8000000, 0),
        (80, '30', 3000000, 0),
      ],
    );

    expect(session.qualityDisplayLabel(120), '4K (60帧)');
    expect(session.qualityDisplayLabel(116), '1080P (60帧)');
    expect(session.qualityDisplayLabel(112), '1080P (高码率)');
    expect(session.qualityDisplayLabel(80), '1080P');
    expect(session.qualityDisplayLabel(126), '杜比视界');
    expect(session.qualityDisplayLabel(125), 'HDR 真彩');
    expect(session.qualityDisplayLabel(127), '8K');
    expect(session.qualityDisplayLabel(64), '720P');
    expect(session.qualityDisplayLabel(999), '清晰度 999');
  });

  test('selected quality drives the dock label and badges', () {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(() {
      session.dispose();
      client.close();
    });
    session.stream = _stream(videos: [(116, '60', 6000000, 0)]);
    session.selectedQuality = 116;
    expect(session.qualityLabel, '1080P (60帧)');
    expect(session.qualityRequiresVip, isTrue);
    expect(session.qualityIsDolby, isFalse);

    session.selectedQuality = 126;
    expect(session.qualityIsDolby, isTrue);
    session.selectedQuality = 80;
    expect(session.qualityRequiresVip, isFalse);
  });

  test('frameRateFor/bandwidthFor expose the best stream per quality', () {
    final info = _stream(
      videos: [(120, '30', 5000000, 0), (120, '120', 15000000, 0)],
    );
    expect(info.frameRateFor(120), 120);
    expect(info.bandwidthFor(120), 15000000);
  });
}
