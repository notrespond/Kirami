import 'dart:io';

import 'package:bilipure/core/download/download_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/models/download_task.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real DASH tracks download and cancel cleanly', (tester) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    final playback = BiliPlaybackService(client);
    addTearDown(client.close);

    final popular = await client.dio.get<Map<String, dynamic>>(
      '/x/web-interface/popular',
      queryParameters: {'ps': 1, 'pn': 1},
    );
    final list = popular.data?['data']?['list'];
    final bvid = list is List && list.isNotEmpty
        ? list.first['bvid']?.toString()
        : null;
    expect(bvid, isNotNull);

    final video = await playback.fetchVideo(bvid!);
    final stream = await playback.fetchPlayback(video, qn: 16);
    final videoTrack = ([
      ...stream.videos,
    ]..sort((a, b) => a.bandwidth.compareTo(b.bandwidth))).first;
    final audioTrack = ([
      ...stream.audios,
    ]..sort((a, b) => a.bandwidth.compareTo(b.bandwidth))).first;

    final root = Directory(
      p.join(Directory.current.path, 'build', 'test-temp', 'download-probe'),
    );
    await root.create(recursive: true);
    final directory = await root.createTemp('run-');
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final videoPath = p.join(directory.path, 'probe.video.m4s');
    final audioPath = p.join(directory.path, 'probe.audio.m4s');
    final task = DownloadTask(
      id: 'probe',
      bvid: video.bvid,
      aid: video.aid,
      title: video.title,
      coverUrl: video.pic,
      ownerName: video.ownerName,
      qualityLabel: downloadQualityLabel(videoTrack.id),
      codec: downloadCodecLabel(videoTrack.codecs),
      estimatedBytes: 1,
      downloadedBytes: 0,
      status: DownloadStatus.downloading,
      videoPath: videoPath,
      audioPath: audioPath,
      createdAt: DateTime.now(),
    );
    final cancel = CancelToken();
    var received = 0;
    Object? failure;
    try {
      await BiliDownloadService(client).download(
        task: task,
        videoUrl: videoTrack.baseUrl,
        audioUrl: audioTrack.baseUrl,
        cancelToken: cancel,
        onProgress: (bytes) {
          received = bytes;
          if (bytes > 64 * 1024 && !cancel.isCancelled) {
            cancel.cancel('probe cancel');
          }
        },
      );
    } catch (error) {
      failure = error;
    }

    expect(received, greaterThan(0), reason: '真实 CDN 应返回下载字节');
    expect(failure, isNotNull, reason: '达到阈值后应主动取消下载');
    expect(File(videoPath).existsSync(), isFalse);
    expect(File(audioPath).existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
