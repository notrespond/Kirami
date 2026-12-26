import 'dart:async';
import 'dart:io';

import '../storage/app_storage.dart';
import 'bundled_tool.dart';

class MediaMuxException implements Exception {
  const MediaMuxException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef ProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Merges a Bilibili DASH video track and audio track into one MP4 with
/// `ffmpeg -c copy` (no re-encoding).
class MediaMuxer {
  MediaMuxer({
    ProcessRunner? runner,
    this.searchDirectories,
    this.pathLookup,
  }) : _runner = runner ?? _defaultRunner;

  final ProcessRunner _runner;
  final List<String>? searchDirectories;
  final Future<String?> Function()? pathLookup;

  static Future<ProcessResult> _defaultRunner(
    String executable,
    List<String> arguments,
  ) => Process.run(executable, arguments, runInShell: false);

  /// Bundled copies win over whatever happens to be on PATH.
  Future<String?> locateFfmpeg() => locateBundledExecutable(
    'ffmpeg.exe',
    subDirectories: const ['ffmpeg', 'tools'],
    searchDirectories: searchDirectories,
    pathLookup: pathLookup,
  );

  /// Writes [output] and returns it. Throws [MediaMuxException] on failure and
  /// never leaves a partial output file behind.
  Future<File> merge({
    required String videoPath,
    required String audioPath,
    required String output,
  }) async {
    final ffmpeg = await locateFfmpeg();
    if (ffmpeg == null) {
      throw const MediaMuxException('未找到 ffmpeg，无法合并音视频（已保留分离文件）');
    }
    final temp = '$output.merging.mp4';
    final tempFile = File(temp);
    if (await tempFile.exists()) await tempFile.delete();
    final ProcessResult result;
    try {
      result = await _runner(ffmpeg, [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        videoPath,
        '-i',
        audioPath,
        '-map',
        '0:v:0',
        '-map',
        '1:a:0',
        '-c',
        'copy',
        // FFmpeg 5.x (including the bundled slim build) marks FLAC-in-MP4
        // experimental; `-strict -2` is harmless for AAC/EAC3 copy muxing.
        '-strict',
        '-2',
        '-movflags',
        '+faststart',
        temp,
      ]);
    } catch (error) {
      throw MediaMuxException('启动 ffmpeg 失败：$error');
    }
    if (result.exitCode != 0 || !await tempFile.exists()) {
      if (await tempFile.exists()) await tempFile.delete();
      final detail = '${result.stderr}'.trim();
      throw MediaMuxException(
        detail.isEmpty
            ? '音视频合并失败（ffmpeg 退出码 ${result.exitCode}）'
            : '音视频合并失败：${detail.split('\n').last.trim()}',
      );
    }
    final target = File(output);
    await AppStorage.replaceFileAtomically(tempFile, target);
    return target;
  }
}
