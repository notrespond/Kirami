import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'bundled_tool.dart';

const kDownloadPauseCancelReason = '__kirami_pause__';

bool isDownloadPauseCancel(Object? error, [CancelToken? token]) {
  if (token?.isCancelled == true &&
      token?.cancelError?.error == kDownloadPauseCancelReason) {
    return true;
  }
  return error is DioException &&
      CancelToken.isCancel(error) &&
      error.error == kDownloadPauseCancelReason;
}

class Aria2Exception implements Exception {
  const Aria2Exception(this.message, {this.exitCode});

  final String message;
  final int? exitCode;

  @override
  String toString() => message;
}

typedef ProcessStarter =
    Future<Process> Function(String executable, List<String> arguments);

/// Multi-connection HTTP/HTTPS downloader backed by bundled `aria2c.exe`.
class Aria2Downloader {
  Aria2Downloader({
    ProcessStarter? starter,
    this.searchDirectories,
    this.pathLookup,
  }) : _starter = starter ?? _defaultStarter;

  final ProcessStarter _starter;
  final List<String>? searchDirectories;
  final Future<String?> Function()? pathLookup;

  static final _progressPattern = RegExp(
    r'(\d+(?:\.\d+)?)\s*(GiB|MiB|KiB|GB|MB|KB|B)/',
  );

  static Future<Process> _defaultStarter(
    String executable,
    List<String> arguments,
  ) => Process.start(executable, arguments, runInShell: false);

  Future<String?> locateAria2() => locateBundledExecutable(
    'aria2c.exe',
    subDirectories: const ['aria2', 'tools'],
    searchDirectories: searchDirectories,
    pathLookup: pathLookup,
  );

  /// Parses downloaded bytes from an `aria2c` console status line such as
  /// `[#15d304 22MiB/30MiB(73%) CN:14 DL:8.6MiB ETA:2s]`.
  @visibleForTesting
  static int? parseDownloadedBytes(String line) {
    final match = _progressPattern.firstMatch(line);
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!);
    if (value == null || !value.isFinite) return null;
    final multiplier = switch (match.group(2)!) {
      'GiB' => 1024 * 1024 * 1024,
      'MiB' => 1024 * 1024,
      'KiB' => 1024,
      'GB' => 1000 * 1000 * 1000,
      'MB' => 1000 * 1000,
      'KB' => 1000,
      _ => 1,
    };
    return (value * multiplier).round();
  }

  /// Builds the `aria2c` CLI arguments for a single output file.
  @visibleForTesting
  static List<String> buildArguments({
    required String url,
    required String outputPath,
    required Map<String, String> headers,
  }) {
    final dir = p.dirname(outputPath);
    final name = p.basename(outputPath);
    return [
      '--dir=$dir',
      '--out=$name',
      '-x16',
      '-s16',
      '-k1M',
      '--file-allocation=none',
      '--continue=true',
      '--allow-overwrite=true',
      '--auto-file-renaming=false',
      '--disable-ipv6=true',
      '--enable-color=false',
      '--console-log-level=warn',
      '--summary-interval=1',
      '--max-tries=3',
      '--retry-wait=1',
      '--connect-timeout=15',
      '--timeout=30',
      for (final entry in headers.entries)
        '--header=${entry.key}: ${entry.value}',
      url,
    ];
  }

  /// Downloads [url] to [outputPath] using `aria2c`.
  ///
  /// Returns `false` if `aria2c.exe` is unavailable so the caller can fall back
  /// directly to Dio without throwing. Throws [Aria2Exception] if `aria2c` ran
  /// and failed, or rethrows [DioException] on cancellation.
  Future<bool> download({
    required String url,
    required String outputPath,
    required Map<String, String> headers,
    required void Function(int) onProgress,
    CancelToken? cancelToken,
  }) async {
    final aria2 = await locateAria2();
    if (aria2 == null) return false;
    if (cancelToken?.isCancelled == true) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: url),
        reason: cancelToken!.cancelError?.error,
      );
    }

    final outputFile = File(outputPath);
    final controlFile = File('$outputPath.aria2');
    await outputFile.parent.create(recursive: true);

    final args = buildArguments(
      url: url,
      outputPath: outputPath,
      headers: headers,
    );
    final Process process;
    try {
      process = await _starter(aria2, args);
    } catch (error) {
      throw Aria2Exception('启动 aria2c 失败：$error');
    }

    var cancelled = false;
    var finished = false;
    unawaited(
      cancelToken?.whenCancel.then((_) {
        cancelled = true;
        if (!finished) process.kill();
      }),
    );

    var maxBytes = 0;
    final errors = <String>[];
    void handleChunk(String chunk, {required bool isError}) {
      for (final rawLine in chunk.split(RegExp(r'[\r\n]+'))) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final bytes = parseDownloadedBytes(line);
        if (bytes != null) {
          if (bytes > maxBytes) {
            maxBytes = bytes;
            onProgress(maxBytes);
          }
          continue;
        }
        if (isError || line.contains('ERROR') || line.contains('Exception')) {
          errors.add(line);
          if (errors.length > 6) errors.removeAt(0);
        }
      }
    }

    const decoder = Utf8Decoder(allowMalformed: true);
    final stdoutDone = process.stdout
        .transform(decoder)
        .listen((chunk) => handleChunk(chunk, isError: false))
        .asFuture<void>();
    final stderrDone = process.stderr
        .transform(decoder)
        .listen((chunk) => handleChunk(chunk, isError: true))
        .asFuture<void>();

    final exitCode = await process.exitCode;
    finished = true;
    await Future.wait([stdoutDone, stderrDone]);

    if (cancelled || cancelToken?.isCancelled == true) {
      if (!isDownloadPauseCancel(null, cancelToken)) {
        await _cleanup(outputFile, controlFile);
      }
      throw cancelToken?.cancelError ??
          DioException.requestCancelled(
            requestOptions: RequestOptions(path: url),
            reason: null,
          );
    }

    if (exitCode != 0 || !await outputFile.exists()) {
      await _cleanup(outputFile, controlFile);
      final detail = errors.isEmpty ? '' : errors.last;
      throw Aria2Exception(
        detail.isEmpty ? 'aria2c 下载失败（退出码 $exitCode）' : 'aria2c 下载失败：$detail',
        exitCode: exitCode,
      );
    }

    if (await controlFile.exists()) {
      try {
        await controlFile.delete();
      } catch (_) {}
    }
    final finalSize = await outputFile.length();
    onProgress(math.max(maxBytes, finalSize));
    return true;
  }

  Future<void> _cleanup(File outputFile, File controlFile) async {
    for (final file in [controlFile, outputFile]) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}
