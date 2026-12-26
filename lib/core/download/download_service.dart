import 'dart:io';

import 'package:dio/dio.dart';

import '../../models/download_task.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';
import '../storage/app_storage.dart';
import 'aria2_downloader.dart';
import 'media_muxer.dart';

abstract interface class DownloadService {
  Future<Directory> directory({String? customDirectory});

  /// Downloads both DASH tracks, merges them into [DownloadTask.outputPath]
  /// and returns the final file size in bytes.
  Future<int> download({
    required DownloadTask task,
    required String videoUrl,
    required String audioUrl,
    required void Function(int) onProgress,
    List<String> videoBackups = const [],
    List<String> audioBackups = const [],
    CancelToken? cancelToken,
  });
}

class BiliDownloadService implements DownloadService {
  BiliDownloadService(
    this.client, {
    MediaMuxer? muxer,
    Aria2Downloader? aria2,
  }) : _muxer = muxer ?? MediaMuxer(),
       _aria2 = aria2 ?? Aria2Downloader();

  final BiliDioClient client;
  final MediaMuxer _muxer;
  final Aria2Downloader _aria2;

  static const _attemptsPerUrl = 2;

  @override
  Future<Directory> directory({String? customDirectory}) async {
    final trimmed = customDirectory?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final custom = Directory(trimmed);
      try {
        if (!await custom.exists()) {
          await custom.create(recursive: true);
        }
        return custom;
      } catch (_) {
        // Fall back to the default AppStorage directory when a custom drive or
        // path is unreachable.
      }
    }
    return AppStorage.resolveDirectory('downloads');
  }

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
    final video = File(task.videoPath);
    final audio = File(task.audioPath);
    final output = task.outputPath.isEmpty
        ? task.videoPath.replaceFirst(RegExp(r'\.video\.m4s$'), '.mp4')
        : task.outputPath;
    await video.parent.create(recursive: true);
    var receivedVideo = 0;
    var receivedAudio = 0;
    void report() => onProgress(receivedVideo + receivedAudio);
    try {
      if (await _isCompleteTrack(video)) {
        receivedVideo = await video.length();
        report();
      } else {
        await _fetch(
          [videoUrl, ...videoBackups],
          task.videoPath,
          cancelToken,
          (received) {
            receivedVideo = received;
            report();
          },
        );
        await _markComplete(video);
      }
      if (await _isCompleteTrack(audio)) {
        receivedAudio = await audio.length();
        report();
      } else {
        await _fetch(
          [audioUrl, ...audioBackups],
          task.audioPath,
          cancelToken,
          (received) {
            receivedAudio = received;
            report();
          },
        );
        await _markComplete(audio);
      }
    } catch (error) {
      if (isDownloadPauseCancel(error, cancelToken)) rethrow;
      await _delete(video);
      await _delete(audio);
      await _delete(File('${task.videoPath}.aria2'));
      await _delete(File('${task.audioPath}.aria2'));
      await _delete(File('${task.videoPath}.done'));
      await _delete(File('${task.audioPath}.done'));
      await _delete(File('${task.videoPath}.part'));
      await _delete(File('${task.audioPath}.part'));
      rethrow;
    }
    final merged = await _muxer.merge(
      videoPath: task.videoPath,
      audioPath: task.audioPath,
      output: output,
    );
    await _delete(video);
    await _delete(audio);
    await _delete(File('${task.videoPath}.done'));
    await _delete(File('${task.audioPath}.done'));
    return merged.length();
  }

  /// Tries bundled `aria2c` first across candidate URLs (preferred CDN first)
  /// for multi-connection speed, falling back to single-stream Dio on error.
  Future<void> _fetch(
    List<String> candidates,
    String path,
    CancelToken? cancelToken,
    void Function(int) onProgress,
  ) async {
    final urls = {
      for (final url in candidates)
        if (url.isNotEmpty) url,
    }.toList();
    if (urls.isEmpty) throw StateError('下载地址不可用');

    var aria2Available = true;
    for (final url in urls) {
      try {
        final handled = await _aria2.download(
          url: url,
          outputPath: path,
          headers: await _headers(url),
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        if (handled) return;
        aria2Available = false;
        break;
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) rethrow;
      } on Aria2Exception {
        // Try the next CDN mirror or fall back to Dio below.
      }
      if (!aria2Available) break;
    }

    await _fetchWithDio(urls, path, cancelToken, onProgress);
  }

  Future<void> _fetchWithDio(
    List<String> urls,
    String path,
    CancelToken? cancelToken,
    void Function(int) onProgress,
  ) async {
    Object? lastError;
    final partPath = '$path.part';
    final partFile = File(partPath);
    for (final url in urls) {
      for (var attempt = 0; attempt < _attemptsPerUrl; attempt++) {
        try {
          await client.dio.download(
            url,
            partPath,
            cancelToken: cancelToken,
            deleteOnError: true,
            options: Options(
              headers: await _headers(url),
              receiveTimeout: const Duration(seconds: 60),
              sendTimeout: const Duration(seconds: 30),
            ),
            onReceiveProgress: (received, _) => onProgress(received),
          );
          await AppStorage.replaceFileAtomically(partFile, File(path));
          return;
        } on DioException catch (error) {
          await _delete(partFile);
          if (CancelToken.isCancel(error)) rethrow;
          lastError = error;
          final status = error.response?.statusCode;
          // 403/404 will not recover on the same host; try the next CDN.
          if (status == 403 || status == 404 || status == 410) break;
          await Future<void>.delayed(const Duration(milliseconds: 400));
        } catch (error) {
          await _delete(partFile);
          rethrow;
        }
      }
    }
    throw lastError ?? StateError('下载失败');
  }

  Future<void> _markComplete(File file) async {
    await AppStorage.writeFileAtomically(File('${file.path}.done'), 'ok');
  }

  Future<bool> _isCompleteTrack(File file) async {
    try {
      if (!await file.exists()) return false;
      if (await File('${file.path}.aria2').exists()) return false;
      if (!await File('${file.path}.done').exists()) return false;
      return await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<Map<String, String>> _headers(String url) async {
    final uri = Uri.tryParse(url);
    final cookies = uri == null
        ? const <String, String>{}
        : await client.streamHeaders(uri);
    return {...ApiConstants.headers, ...cookies};
  }
}
