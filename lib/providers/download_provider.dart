import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/download/aria2_downloader.dart';
import '../core/download/download_service.dart';
import '../core/download/download_store.dart';
import '../core/network/api_exception.dart';
import '../models/download_task.dart';
import '../models/playback_stream.dart';
import '../models/video_detail.dart';
import 'app_providers.dart';
import 'app_settings_provider.dart';
import 'player_providers.dart';

final downloadStoreProvider = Provider<DownloadStore>((ref) => DownloadStore());

final downloadServiceProvider = FutureProvider<DownloadService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliDownloadService(client);
});

class DownloadState {
  const DownloadState({
    this.tasks = const [],
    this.loaded = false,
    this.directory = '',
    this.isCustomDirectory = false,
    this.speeds = const {},
  });

  final List<DownloadTask> tasks;
  final bool loaded;
  final String directory;
  final bool isCustomDirectory;

  /// Transient download speed in bytes/sec keyed by task id.
  final Map<String, int> speeds;

  int speedFor(String id) => speeds[id] ?? 0;

  DownloadState copyWith({
    List<DownloadTask>? tasks,
    bool? loaded,
    String? directory,
    bool? isCustomDirectory,
    Map<String, int>? speeds,
  }) => DownloadState(
    tasks: tasks ?? this.tasks,
    loaded: loaded ?? this.loaded,
    directory: directory ?? this.directory,
    isCustomDirectory: isCustomDirectory ?? this.isCustomDirectory,
    speeds: speeds ?? this.speeds,
  );

  int get completedCount =>
      tasks.where((task) => task.status == DownloadStatus.completed).length;
}

final downloadProvider = NotifierProvider<DownloadController, DownloadState>(
  DownloadController.new,
);

class DownloadController extends Notifier<DownloadState> {
  final Map<String, CancelToken> _cancelTokens = {};
  final Set<String> _pausingIds = {};
  Future<void> _saveQueue = Future.value();
  bool _running = false;

  @override
  DownloadState build() {
    ref.listen<String>(
      appSettingsProvider.select((s) => s.downloadDirectory),
      (_, next) => unawaited(_syncDirectory(next)),
    );
    unawaited(_load());
    return const DownloadState();
  }

  Future<void> _syncDirectory(String customDir) async {
    try {
      final service = await ref.read(downloadServiceProvider.future);
      final resolved = await service.directory(customDirectory: customDir);
      final trimmed = customDir.trim();
      state = state.copyWith(
        directory: resolved.path,
        isCustomDirectory: trimmed.isNotEmpty,
      );
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final store = ref.read(downloadStoreProvider);
      final tasks = await store.load();
      var changed = false;
      final normalized = <DownloadTask>[];
      for (final task in tasks) {
        if (task.status == DownloadStatus.completed ||
            task.status == DownloadStatus.paused) {
          normalized.add(task);
          continue;
        }
        changed = true;
        normalized.add(
          task.copyWith(
            status: DownloadStatus.failed,
            error: task.status == DownloadStatus.failed
                ? task.error
                : '应用重启，下载未完成',
          ),
        );
      }
      final configuredDir = ref.read(appSettingsProvider).downloadDirectory.trim();
      String directory = '';
      try {
        final service = await ref.read(downloadServiceProvider.future);
        directory = (await service.directory(customDirectory: configuredDir)).path;
      } catch (_) {
        directory = '';
      }
      state = DownloadState(
        tasks: normalized,
        loaded: true,
        directory: directory,
        isCustomDirectory: configuredDir.isNotEmpty,
      );
      if (changed) await _persist();
    } catch (_) {
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> setCustomDirectory(String rawPath) async {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) {
      await resetDirectory();
      return;
    }
    final dir = Directory(trimmed);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final probe = File(
      p.join(
        dir.path,
        '.kirami-write-test-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await probe.writeAsString('', flush: true);
    if (await probe.exists()) await probe.delete();

    await ref.read(appSettingsProvider.notifier).setDownloadDirectory(dir.path);
    state = state.copyWith(directory: dir.path, isCustomDirectory: true);
  }

  Future<void> resetDirectory() async {
    await ref.read(appSettingsProvider.notifier).setDownloadDirectory('');
    final service = await ref.read(downloadServiceProvider.future);
    final defaultDir = await service.directory();
    state = state.copyWith(
      directory: defaultDir.path,
      isCustomDirectory: false,
    );
  }

  Future<void> enqueue(
    VideoDetail video,
    PlaybackStreamInfo stream,
    int qn,
  ) async {
    final existing = state.tasks.where(
      (task) =>
          task.bvid == video.bvid &&
          task.cid == video.cid &&
          task.qualityLabel == downloadQualityLabel(qn),
    );
    if (existing.any(
      (task) =>
          task.status == DownloadStatus.completed ||
          task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.queued,
    )) {
      return;
    }
    final videoStream = stream.videoFor(qn) ?? stream.bestVideo;
    final audio = stream.bestAudio;
    final configuredDir = ref.read(appSettingsProvider).downloadDirectory;
    final directory = await ref.read(downloadServiceProvider.future);
    final target = await directory.directory(customDirectory: configuredDir);
    await target.create(recursive: true);
    final id = video.cid > 0
        ? '${video.bvid}_${video.cid}_$qn'
        : '${video.bvid}_$qn';
    final bytes =
        ((videoStream.bandwidth + audio.bandwidth) *
                video.duration.inSeconds /
                8)
            .round();
    final task = DownloadTask(
      id: id,
      bvid: video.bvid,
      aid: video.aid,
      cid: video.cid,
      title: video.title,
      coverUrl: video.pic,
      ownerName: video.ownerName,
      qualityLabel: downloadQualityLabel(qn),
      codec: downloadCodecLabel(videoStream.codecs),
      estimatedBytes: bytes,
      downloadedBytes: 0,
      status: DownloadStatus.queued,
      videoPath: p.join(target.path, '$id.video.m4s'),
      audioPath: p.join(target.path, '$id.audio.m4s'),
      outputPath: p.join(target.path, '${_safeFileName(video.title)}_$id.mp4'),
      createdAt: DateTime.now(),
    );
    state = state.copyWith(
      tasks: [
        task,
        for (final item in state.tasks)
          if (item.id != id) item,
      ],
      directory: target.path,
      isCustomDirectory: configuredDir.trim().isNotEmpty,
    );
    _downloadUrls[id] = (
      video: videoStream.preferredUrl,
      audio: audio.preferredUrl,
      videoBackups: [videoStream.baseUrl, ...videoStream.backupUrls],
      audioBackups: [audio.baseUrl, ...audio.backupUrls],
      cachedAt: DateTime.now(),
    );
    await _persist();
    unawaited(_runQueue());
  }

  Future<void> _runQueue() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final queued = state.tasks
            .where((task) => task.status == DownloadStatus.queued)
            .firstOrNull;
        if (queued == null) break;
        await _runTask(queued);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _runTask(DownloadTask task) async {
    final service = await ref.read(downloadServiceProvider.future);
    final token = CancelToken();
    final runDone = Completer<void>();
    _cancelTokens[task.id] = token;
    _activeRuns[task.id] = runDone;
    bool isCurrent() => identical(_cancelTokens[task.id], token);
    final meter = _SpeedMeter();
    var activeTask = task.copyWith(
      status: DownloadStatus.downloading,
      clearError: true,
    );
    _replace(activeTask);
    try {
      final videoUrl = await _resolveStreamUrls(activeTask);
      if (!isCurrent()) return;
      if (videoUrl == null) {
        throw StateError('下载地址不可用');
      }
      final received = await service.download(
        task: activeTask,
        videoUrl: videoUrl.video,
        audioUrl: videoUrl.audio,
        videoBackups: videoUrl.videoBackups,
        audioBackups: videoUrl.audioBackups,
        cancelToken: token,
        onProgress: (bytes) {
          if (!isCurrent() || _pausingIds.contains(task.id)) return;
          activeTask = activeTask.copyWith(downloadedBytes: bytes);
          _replace(activeTask, speed: meter.sample(bytes));
        },
      );
      if (!isCurrent()) return;
      if (_pausingIds.remove(task.id)) {
        _replace(
          activeTask.copyWith(status: DownloadStatus.paused, clearError: true),
          clearSpeed: true,
        );
        await _persist();
        return;
      }
      _downloadUrls.remove(task.id);
      _replace(
        activeTask.copyWith(
          status: DownloadStatus.completed,
          downloadedBytes: received,
          estimatedBytes: received,
          clearError: true,
        ),
        clearSpeed: true,
      );
      await _persist();
    } catch (error) {
      if (!isCurrent()) return;
      if (_pausingIds.remove(task.id) || isDownloadPauseCancel(error, token)) {
        _replace(
          activeTask.copyWith(status: DownloadStatus.paused, clearError: true),
          clearSpeed: true,
        );
        await _persist();
        return;
      }
      if (token.isCancelled) {
        _removeTask(task.id);
        return;
      }
      _downloadUrls.remove(task.id);
      _replace(
        activeTask.copyWith(status: DownloadStatus.failed, error: _errorText(error)),
        clearSpeed: true,
      );
      await _persist();
    } finally {
      if (identical(_cancelTokens[task.id], token)) {
        _cancelTokens.remove(task.id);
        _pausingIds.remove(task.id);
        if (state.speeds.containsKey(task.id)) {
          final nextSpeeds = Map<String, int>.from(state.speeds)
            ..remove(task.id);
          state = state.copyWith(speeds: Map.unmodifiable(nextSpeeds));
        }
      }
      if (identical(_activeRuns[task.id], runDone)) {
        _activeRuns.remove(task.id);
      }
      if (!runDone.isCompleted) runDone.complete();
    }
  }

  Future<void> pause(String id) async {
    final task = state.tasks.where((item) => item.id == id).firstOrNull;
    if (task == null) return;
    if (task.status != DownloadStatus.downloading &&
        task.status != DownloadStatus.queued) {
      return;
    }
    if (task.status == DownloadStatus.downloading) {
      _pausingIds.add(id);
      _cancelTokens[id]?.cancel(kDownloadPauseCancelReason);
    }
    _replace(
      task.copyWith(status: DownloadStatus.paused, clearError: true),
      clearSpeed: true,
    );
    await _persist();
  }

  Future<void> resume(String id) async {
    final task = state.tasks.where((item) => item.id == id).firstOrNull;
    if (task == null) return;
    if (task.status != DownloadStatus.paused &&
        task.status != DownloadStatus.failed) {
      return;
    }
    _pausingIds.remove(id);
    _replace(
      task.copyWith(status: DownloadStatus.queued, clearError: true),
      clearSpeed: true,
    );
    await _persist();
    unawaited(_runQueue());
  }

  static const _urlCacheTtl = Duration(minutes: 25);

  Future<
    ({
      String video,
      String audio,
      List<String> videoBackups,
      List<String> audioBackups,
    })?
  >
  _resolveStreamUrls(DownloadTask task) async {
    final cached = _downloadUrls[task.id];
    if (cached != null &&
        DateTime.now().difference(cached.cachedAt) < _urlCacheTtl) {
      return (
        video: cached.video,
        audio: cached.audio,
        videoBackups: cached.videoBackups,
        audioBackups: cached.audioBackups,
      );
    }
    _downloadUrls.remove(task.id);
    if (task.bvid.isEmpty) return null;
    try {
      final playback = await ref.read(playbackServiceProvider.future);
      var cid = task.cid;
      if (cid <= 0) {
        final detail = await playback.fetchVideo(task.bvid);
        cid = detail.cid;
      }
      if (cid <= 0) return null;
      final qn = _qnFromTaskId(task.id);
      final stream = await playback.fetchPlaybackByCid(
        task.bvid,
        cid,
        qn: qn,
      );
      final videoStream = stream.videoFor(qn) ?? stream.bestVideo;
      final audio = stream.bestAudio;
      final urls = (
        video: videoStream.preferredUrl,
        audio: audio.preferredUrl,
        videoBackups: [videoStream.baseUrl, ...videoStream.backupUrls],
        audioBackups: [audio.baseUrl, ...audio.backupUrls],
      );
      _downloadUrls[task.id] = (
        video: urls.video,
        audio: urls.audio,
        videoBackups: urls.videoBackups,
        audioBackups: urls.audioBackups,
        cachedAt: DateTime.now(),
      );
      return urls;
    } catch (_) {
      return null;
    }
  }

  static int _qnFromTaskId(String id) {
    final index = id.lastIndexOf('_');
    if (index < 0 || index >= id.length - 1) return 80;
    return int.tryParse(id.substring(index + 1)) ?? 80;
  }

  final Map<String, Completer<void>> _activeRuns = {};
  final Map<
    String,
    ({
      String video,
      String audio,
      List<String> videoBackups,
      List<String> audioBackups,
      DateTime cachedAt,
    })
  >
  _downloadUrls = {};

  static String _safeFileName(String value) {
    final cleaned = value
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .trim();
    if (cleaned.isEmpty) return 'video';
    return cleaned.length > 60 ? cleaned.substring(0, 60).trim() : cleaned;
  }

  Future<void> remove(String id) async {
    _pausingIds.remove(id);
    final activeRun = _activeRuns[id];
    final token = _cancelTokens.remove(id);
    if (token != null) token.cancel('用户取消下载');
    final task = state.tasks.where((item) => item.id == id).firstOrNull;
    _removeTask(id);
    if (activeRun != null && !activeRun.isCompleted) {
      await activeRun.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () {},
      );
    }
    if (task != null) await _deleteFiles(task);
    _downloadUrls.remove(id);
    await _persist();
  }

  Future<void> _deleteFiles(DownloadTask task) async {
    for (final path in [
      task.videoPath,
      '${task.videoPath}.aria2',
      '${task.videoPath}.done',
      '${task.videoPath}.part',
      task.audioPath,
      '${task.audioPath}.aria2',
      '${task.audioPath}.done',
      '${task.audioPath}.part',
      task.outputPath,
    ]) {
      if (path.isEmpty) continue;
      final file = File(path);
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Clears completed rows from the list while preserving finished files on disk.
  Future<void> clearCompleted() async {
    final completed = state.tasks
        .where((task) => task.status == DownloadStatus.completed)
        .toList();
    state = state.copyWith(
      tasks: [
        for (final task in state.tasks)
          if (task.status != DownloadStatus.completed) task,
      ],
    );
    for (final task in completed) {
      _downloadUrls.remove(task.id);
    }
    await _persist();
  }

  void _replace(DownloadTask task, {int? speed, bool clearSpeed = false}) {
    var nextSpeeds = state.speeds;
    if (clearSpeed && nextSpeeds.containsKey(task.id)) {
      nextSpeeds = Map<String, int>.from(nextSpeeds)..remove(task.id);
    } else if (speed != null && speed > 0) {
      nextSpeeds = {...nextSpeeds, task.id: speed};
    }
    state = state.copyWith(
      tasks: [for (final item in state.tasks) item.id == task.id ? task : item],
      speeds: nextSpeeds == state.speeds ? null : Map.unmodifiable(nextSpeeds),
    );
  }

  void _removeTask(String id) {
    final nextSpeeds = state.speeds.containsKey(id)
        ? Map<String, int>.unmodifiable(
            Map<String, int>.from(state.speeds)..remove(id),
          )
        : null;
    state = state.copyWith(
      tasks: [
        for (final item in state.tasks)
          if (item.id != id) item,
      ],
      speeds: nextSpeeds,
    );
  }

  Future<void> _persist() {
    final snapshot = List<DownloadTask>.unmodifiable(state.tasks);
    _saveQueue = _saveQueue
        .catchError((Object _) {})
        .then((_) => ref.read(downloadStoreProvider).save(snapshot));
    return _saveQueue;
  }

  String _errorText(Object error) {
    if (error is BiliApiException) return error.message;
    if (error is DioException) {
      return error.message ?? '网络请求失败';
    }
    if (error is StateError) return error.message;
    return '$error';
  }
}

class _SpeedMeter {
  final Stopwatch _watch = Stopwatch()..start();
  int _lastBytes = 0;
  int _lastSampleMs = 0;
  double _smoothed = 0;

  int sample(int bytes) {
    if (bytes <= _lastBytes) return _smoothed.round();
    final nowMs = _watch.elapsedMilliseconds;
    final dtMs = nowMs - _lastSampleMs;
    if (dtMs < 200 && _smoothed > 0) return _smoothed.round();
    if (dtMs > 0) {
      final instant = (bytes - _lastBytes) * 1000.0 / dtMs;
      _smoothed = _smoothed <= 0 ? instant : _smoothed * 0.6 + instant * 0.4;
      _lastBytes = bytes;
      _lastSampleMs = nowMs;
    }
    return _smoothed.round();
  }
}
