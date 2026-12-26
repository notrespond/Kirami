import 'dart:async';
import 'dart:io';

import 'package:bilipure/core/download/download_service.dart';
import 'package:bilipure/core/download/download_store.dart';
import 'package:bilipure/models/download_task.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/download_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryDownloadStore extends DownloadStore {
  _MemoryDownloadStore([List<DownloadTask> initial = const []])
    : tasks = [...initial];

  List<DownloadTask> tasks;

  @override
  Future<List<DownloadTask>> load() async => List.unmodifiable(tasks);

  @override
  Future<void> save(List<DownloadTask> value) async {
    tasks = [...value];
  }
}

class _FakeDownloadService implements DownloadService {
  _FakeDownloadService(this.root);

  final Directory root;
  final downloads = <({DownloadTask task, String video, String audio})>[];

  @override
  Future<Directory> directory({String? customDirectory}) async => root;

  @override
  Future<int> download({
    required DownloadTask task,
    required String videoUrl,
    required String audioUrl,
    required void Function(int) onProgress,
    List<String> videoBackups = const [],
    List<String> audioBackups = const [],
    CancelToken? cancelToken,
  }) async {
    downloads.add((task: task, video: videoUrl, audio: audioUrl));
    await File(task.videoPath).writeAsString('video');
    onProgress(50);
    await File(task.audioPath).writeAsString('audio');
    onProgress(100);
    await File(task.outputPath).writeAsString('merged');
    return 100;
  }
}

VideoDetail _video() => const VideoDetail(
  aid: 1,
  bvid: 'BV1xx411c7mD',
  title: '离线测试',
  tid: 1,
  cid: 1,
  duration: Duration(minutes: 1),
  pic: '',
  ownerName: 'UP',
  ownerFace: '',
  description: '',
  viewCount: 1,
  danmakuCount: 1,
  pages: [],
);

PlaybackStreamInfo _stream() => const PlaybackStreamInfo(
  quality: 80,
  qualities: [],
  videos: [
    DashVideoStream(
      id: 80,
      baseUrl: 'https://cdn.example.com/video.m4s',
      backupUrls: [],
      bandwidth: 800000,
      width: 1920,
      height: 1080,
      frameRate: '30',
      codecs: 'avc1.640032',
    ),
  ],
  audios: [
    DashAudioStream(
      id: 30280,
      baseUrl: 'https://cdn.example.com/audio.m4s',
      backupUrls: [],
      bandwidth: 128000,
      codecs: 'mp4a.40.2',
    ),
  ],
);

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('download state did not settle');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory directory;
  late _MemoryDownloadStore store;
  late _FakeDownloadService service;
  late ProviderContainer container;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bilipure-download-');
    store = _MemoryDownloadStore();
    service = _FakeDownloadService(directory);
    container = ProviderContainer(
      overrides: [
        downloadStoreProvider.overrideWithValue(store),
        downloadServiceProvider.overrideWith((ref) async => service),
      ],
    );
    await _waitFor(() => container.read(downloadProvider).loaded);
  });

  tearDown(() async {
    container.dispose();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('enqueue downloads tracks, reports progress and persists', () async {
    final observedStatuses = <DownloadStatus>[];
    container.listen(downloadProvider, (_, next) {
      if (next.tasks.isNotEmpty) {
        observedStatuses.add(next.tasks.single.status);
      }
    });
    final controller = container.read(downloadProvider.notifier);
    await controller.enqueue(_video(), _stream(), 80);

    final queued = container.read(downloadProvider);
    expect(queued.tasks, hasLength(1));
    expect(queued.tasks.single.qualityLabel, '1080P');
    expect(queued.tasks.single.codec, 'AVC');
    expect(queued.directory, directory.path);

    await _waitFor(
      () =>
          container.read(downloadProvider).tasks.single.status ==
          DownloadStatus.completed,
    );
    final completed = container.read(downloadProvider).tasks.single;
    expect(observedStatuses, contains(DownloadStatus.downloading));
    expect(
      observedStatuses.skipWhile((s) => s == DownloadStatus.queued),
      isNot(contains(DownloadStatus.queued)),
    );
    expect(completed.downloadedBytes, 100);
    expect(completed.progress, 1);
    expect(File(completed.videoPath).existsSync(), isTrue);
    expect(File(completed.audioPath).existsSync(), isTrue);
    expect(completed.outputPath, endsWith('.mp4'));
    expect(File(completed.outputPath).existsSync(), isTrue);
    expect(service.downloads.single.video, contains('video.m4s'));
    expect(service.downloads.single.audio, contains('audio.m4s'));
    expect(store.tasks.single.status, DownloadStatus.completed);

    await controller.remove(completed.id);
    expect(container.read(downloadProvider).tasks, isEmpty);
    expect(File(completed.videoPath).existsSync(), isFalse);
    expect(File(completed.audioPath).existsSync(), isFalse);
    expect(File(completed.outputPath).existsSync(), isFalse);
    expect(store.tasks, isEmpty);
  });

  test('rejects duplicate active downloads', () async {
    final controller = container.read(downloadProvider.notifier);
    await controller.enqueue(_video(), _stream(), 80);
    await _waitFor(
      () =>
          container.read(downloadProvider).tasks.single.status ==
          DownloadStatus.completed,
    );
    await controller.enqueue(_video(), _stream(), 80);
    expect(container.read(downloadProvider).tasks, hasLength(1));
  });

  test('marks interrupted tasks failed on restart', () async {
    container.dispose();
    final interrupted = DownloadTask(
      id: 'BV1_80',
      bvid: 'BV1xx411c7mD',
      aid: 1,
      title: '未完成',
      coverUrl: '',
      ownerName: 'UP',
      qualityLabel: '1080P',
      codec: 'AVC',
      estimatedBytes: 100,
      downloadedBytes: 40,
      status: DownloadStatus.downloading,
      videoPath: '${directory.path}/v.m4s',
      audioPath: '${directory.path}/a.m4s',
      createdAt: DateTime.now(),
    );
    final restartStore = _MemoryDownloadStore([interrupted]);
    container = ProviderContainer(
      overrides: [
        downloadStoreProvider.overrideWithValue(restartStore),
        downloadServiceProvider.overrideWith((ref) async => service),
      ],
    );
    await _waitFor(() => container.read(downloadProvider).loaded);
    final task = container.read(downloadProvider).tasks.single;
    expect(task.status, DownloadStatus.failed);
    expect(task.error, '应用重启，下载未完成');
    expect(restartStore.tasks.single.status, DownloadStatus.failed);
  });

  test('clearCompleted removes task records without deleting merged files', () async {
    final controller = container.read(downloadProvider.notifier);
    await controller.enqueue(_video(), _stream(), 80);
    await _waitFor(
      () =>
          container.read(downloadProvider).tasks.single.status ==
          DownloadStatus.completed,
    );
    final completed = container.read(downloadProvider).tasks.single;
    expect(File(completed.outputPath).existsSync(), isTrue);

    await controller.clearCompleted();
    expect(container.read(downloadProvider).tasks, isEmpty);
    expect(store.tasks, isEmpty);
    expect(File(completed.outputPath).existsSync(), isTrue);
  });

  test('formatDownloadSpeed formats byte rates readably', () {
    expect(formatDownloadSpeed(0), '');
    expect(formatDownloadSpeed(512), '512 B/s');
    expect(formatDownloadSpeed(512 * 1024), '512 KB/s');
    expect(formatDownloadSpeed((12.4 * 1024 * 1024).round()), '12.4 MB/s');
  });

  test('pauses active download preserving files and resumes to completion', () async {
    final pauseGate = Completer<void>();
    final started = Completer<void>();
    var attempt = 0;

    final pausable = _PausableDownloadService(
      directory,
      onStart: (task, onProgress, token) async {
        attempt++;
        if (attempt == 1) {
          await File(task.videoPath).writeAsString('part');
          await File('${task.videoPath}.aria2').writeAsString('ctrl');
          onProgress(40);
          if (!started.isCompleted) started.complete();
          await token?.whenCancel;
          throw token?.cancelError ?? StateError('cancelled');
        }
        await pauseGate.future;
        await File(task.outputPath).writeAsString('merged');
        onProgress(100);
        return 100;
      },
    );

    container.dispose();
    container = ProviderContainer(
      overrides: [
        downloadStoreProvider.overrideWithValue(store),
        downloadServiceProvider.overrideWith((ref) async => pausable),
      ],
    );
    await _waitFor(() => container.read(downloadProvider).loaded);

    final controller = container.read(downloadProvider.notifier);
    await controller.enqueue(_video(), _stream(), 80);
    await started.future;

    await controller.pause('BV1xx411c7mD_1_80');
    final paused = container.read(downloadProvider).tasks.single;
    expect(paused.status, DownloadStatus.paused);
    expect(paused.downloadedBytes, 40);
    expect(File(paused.videoPath).existsSync(), isTrue);
    expect(File('${paused.videoPath}.aria2').existsSync(), isTrue);

    pauseGate.complete();
    await controller.resume('BV1xx411c7mD_1_80');
    await _waitFor(
      () =>
          container.read(downloadProvider).tasks.single.status ==
          DownloadStatus.completed,
    );
    expect(container.read(downloadProvider).tasks.single.downloadedBytes, 100);
  });
}

class _PausableDownloadService implements DownloadService {
  _PausableDownloadService(this.root, {required this.onStart});

  final Directory root;
  final Future<int> Function(
    DownloadTask task,
    void Function(int) onProgress,
    CancelToken? token,
  )
  onStart;

  @override
  Future<Directory> directory({String? customDirectory}) async => root;

  @override
  Future<int> download({
    required DownloadTask task,
    required String videoUrl,
    required String audioUrl,
    required void Function(int) onProgress,
    List<String> videoBackups = const [],
    List<String> audioBackups = const [],
    CancelToken? cancelToken,
  }) => onStart(task, onProgress, cancelToken);
}
