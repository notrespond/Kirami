import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../../models/update_manifest.dart';
import '../constants/api_constants.dart';
import '../constants/update_constants.dart';

enum UpdateErrorKind {
  networkTimeout,
  insecureUrl,
  manifestNotFound,
  downloadInterrupted,
  hashMismatch,
  unknown,
}

/// A classified update failure. Extends [StateError] so existing callers and
/// tests keep their `isA<StateError>()` checks while the UI can show a
/// user-readable cause.
class UpdateException extends StateError {
  UpdateException(this.kind, super.message);

  final UpdateErrorKind kind;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.manifest,
    required this.release,
    required this.available,
  });

  final UpdateManifest manifest;
  final UpdateRelease release;
  final bool available;
}

abstract interface class UpdateService {
  bool get configured;

  Future<UpdateCheckResult> check({
    required String channel,
    required String currentVersion,
    required int currentBuildNumber,
  });

  Future<String> download(
    UpdateRelease release, {
    required void Function(double progress) onProgress,
    void Function(int received, int total)? onBytes,
    void Function()? onVerifying,
    void Function(String source)? onSource,
    CancelToken? cancelToken,
    bool preferFallback = false,
  });

  /// Returns a previously verified installer for [release], or null when the
  /// cached file is missing/tampered.
  Future<String?> cachedInstaller(UpdateRelease release);

  /// Removes cached installers that are not newer than the running version.
  Future<void> cleanupStaleCache({required String currentVersion});

  Future<void> launch(String path);
}

class BiliUpdateService implements UpdateService {
  BiliUpdateService({
    Dio? dio,
    String? primaryUrl,
    String? fallbackUrl,
    String? manifestUrl,
    this.manifestTimeout = UpdateConstants.manifestTimeout,
  }) : dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 30),
               headers: ApiConstants.headers,
             ),
           ),
       primaryUrl = primaryUrl ?? manifestUrl ?? '',
       fallbackUrl = fallbackUrl ?? '';

  final Dio dio;
  final String primaryUrl;
  final String fallbackUrl;
  final Duration manifestTimeout;

  String get _primary => primaryUrl.trim();
  String get _fallback => fallbackUrl.trim();

  List<String> get _sources {
    final seen = <String>{};
    return [
      if (isValidUpdateUrl(_primary) && seen.add(_primary)) _primary,
      if (isValidUpdateUrl(_fallback) && seen.add(_fallback)) _fallback,
    ];
  }

  @override
  bool get configured => _sources.isNotEmpty;

  @override
  Future<UpdateCheckResult> check({
    required String channel,
    required String currentVersion,
    required int currentBuildNumber,
  }) async {
    if (!configured) {
      throw UpdateException(UpdateErrorKind.manifestNotFound, '未配置更新源');
    }
    final manifest = await _fetchManifest();
    final matching = [
      for (final release in manifest.releases)
        if (release.channel == channel) release,
    ];
    final latest = matching.isEmpty ? manifest.latest : matching.first;
    if (latest.version.isEmpty) {
      throw const FormatException('更新清单缺少版本号');
    }
    if (!RegExp(r'^\d+(\.\d+){1,3}(?:[-+][0-9A-Za-z.-]+)?$')
        .hasMatch(latest.version)) {
      throw const FormatException('更新清单版本号格式无效');
    }
    final available = isNewerRelease(
      latest,
      currentVersion: currentVersion,
      currentBuildNumber: currentBuildNumber,
    );
    if (available) {
      if (!isValidUpdateUrl(latest.downloadUrl)) {
        throw const FormatException('更新下载地址不是 HTTPS');
      }
      if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(latest.sha256)) {
        throw const FormatException('更新包 SHA256 格式无效');
      }
      if (latest.fallbackUrl.isNotEmpty &&
          !isValidUpdateUrl(latest.fallbackUrl)) {
        throw const FormatException('备用下载地址不是 HTTPS');
      }
      if (latest.fileSize < 0) {
        throw const FormatException('更新包大小无效');
      }
    }
    return UpdateCheckResult(
      manifest: manifest,
      release: latest,
      available: available,
    );
  }

  Future<UpdateManifest> _fetchManifest() async {
    if (_sources.isEmpty) {
      throw UpdateException(UpdateErrorKind.manifestNotFound, '未配置更新源');
    }
    Object? lastError;
    for (final url in _sources) {
      try {
        // Read bytes and decode explicitly: GitHub raw/release assets can be
        // served as text/plain or application/octet-stream, and Dio's default
        // JSON transformer would not decode those into a Map.
        final response = await dio
            .get<List<int>>(
              url,
              options: Options(responseType: ResponseType.bytes),
            )
            .timeout(manifestTimeout);
        final bytes = response.data;
        if (bytes == null || bytes.isEmpty) {
          throw const FormatException('更新清单为空');
        }
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('更新清单格式无效');
        }
        return UpdateManifest.fromJson(decoded);
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError is DioException &&
        (lastError.type == DioExceptionType.connectionTimeout ||
            lastError.type == DioExceptionType.receiveTimeout ||
            lastError.type == DioExceptionType.sendTimeout)) {
      throw UpdateException(
        UpdateErrorKind.networkTimeout,
        '更新清单请求超时，请检查网络后重试',
      );
    }
    throw UpdateException(
      UpdateErrorKind.manifestNotFound,
      '找不到更新清单，请检查网络或更新源',
    );
  }

  String _safeVersion(String version) =>
      version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');

  File _targetFile(UpdateRelease release) {
    final safeVersion = _safeVersion(release.version);
    return File(
      p.join(
        Directory.systemTemp.path,
        'KiramiUpdate',
        safeVersion,
        'Kirami-Setup-$safeVersion-x64.exe',
      ),
    );
  }

  @override
  Future<String?> cachedInstaller(UpdateRelease release) async {
    final target = _targetFile(release);
    if (!await target.exists()) return null;
    final valid = await _verifyFile(target, release);
    if (!valid) {
      try {
        await target.delete();
      } catch (_) {
        // A locked stale file is ignored; the next download overwrites it.
      }
      return null;
    }
    return target.path;
  }

  Future<bool> _verifyFile(File file, UpdateRelease release) async {
    try {
      final length = await file.length();
      if (release.fileSize > 0 && length != release.fileSize) return false;
      if (release.sha256.isEmpty) return false;
      final path = file.path;
      final digest = await Isolate.run(() => _sha256File(path));
      return digest == release.sha256.toLowerCase();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> download(
    UpdateRelease release, {
    required void Function(double progress) onProgress,
    void Function(int received, int total)? onBytes,
    void Function()? onVerifying,
    void Function(String source)? onSource,
    CancelToken? cancelToken,
    bool preferFallback = false,
  }) async {
    final cached = await cachedInstaller(release);
    if (cached != null) {
      onSource?.call('cache');
      onProgress(1);
      onBytes?.call(release.fileSize, release.fileSize);
      return cached;
    }
    final primary = isValidUpdateUrl(release.downloadUrl)
        ? release.downloadUrl
        : '';
    final fallback = release.fallbackUrl.isNotEmpty &&
            isValidUpdateUrl(release.fallbackUrl)
        ? release.fallbackUrl
        : '';
    final urls = <String>[
      if (preferFallback && fallback.isNotEmpty) fallback,
      if (primary.isNotEmpty) primary,
      if (!preferFallback && fallback.isNotEmpty) fallback,
    ];
    if (urls.isEmpty) {
      throw UpdateException(
        UpdateErrorKind.insecureUrl,
        '更新下载地址不是 HTTPS',
      );
    }
    final target = _targetFile(release);
    final directory = target.parent;
    await directory.create(recursive: true);
    final part = File('${target.path}.part');

    Object? lastError;
    for (var index = 0; index < urls.length; index++) {
      final url = urls[index];
      if (cancelToken?.isCancelled ?? false) {
        await _deleteQuietly(part);
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: '用户取消下载',
        );
      }
      final source = url == release.downloadUrl ? 'primary' : 'fallback';
      onSource?.call(source);
      try {
        await _deleteQuietly(part);
        onProgress(0);
        onBytes?.call(0, release.fileSize);
        await dio.download(
          url,
          part.path,
          cancelToken: cancelToken,
          options: Options(
            headers: ApiConstants.headers,
            receiveTimeout: const Duration(minutes: 30),
          ),
          onReceiveProgress: (received, total) {
            final effectiveTotal =
                total > 0 ? total : release.fileSize;
            if (effectiveTotal > 0) {
              onProgress((received / effectiveTotal).clamp(0.0, 1.0));
            }
            onBytes?.call(received, effectiveTotal);
          },
        );
        if (release.fileSize > 0) {
          final length = await part.length();
          if (length != release.fileSize) {
            throw UpdateException(
              UpdateErrorKind.downloadInterrupted,
              '下载文件大小与清单不一致',
            );
          }
        }
        onVerifying?.call();
        final partPath = part.path;
        final digest = await Isolate.run(() => _sha256File(partPath));
        if (cancelToken?.isCancelled ?? false) {
          await _deleteQuietly(part);
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: url),
            reason: '用户取消下载',
          );
        }
        if (digest != release.sha256.toLowerCase()) {
          throw UpdateException(
            UpdateErrorKind.hashMismatch,
            '安装包 SHA-256 完整性校验失败',
          );
        }
        if (await target.exists()) await target.delete();
        await part.rename(target.path);
        onProgress(1);
        return target.path;
      } catch (error) {
        lastError = error;
        await _deleteQuietly(part);
        if (cancelToken?.isCancelled ?? false) rethrow;
      }
    }
    if (lastError is UpdateException) throw lastError;
    if (lastError is DioException &&
        (lastError.type == DioExceptionType.connectionTimeout ||
            lastError.type == DioExceptionType.receiveTimeout ||
            lastError.type == DioExceptionType.sendTimeout)) {
      throw UpdateException(
        UpdateErrorKind.networkTimeout,
        '下载超时，请稍后重试或切换备用源',
      );
    }
    throw UpdateException(
      UpdateErrorKind.downloadInterrupted,
      '下载中断，请重试或切换备用源',
    );
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // A locked temp file is reported by the next attempt or by launch.
    }
  }

  @override
  Future<void> cleanupStaleCache({required String currentVersion}) async {
    final root = Directory(
      p.join(Directory.systemTemp.path, 'KiramiUpdate'),
    );
    if (!await root.exists()) return;
    try {
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        if (!RegExp(r'^\d+\.\d+').hasMatch(name)) continue;
        if (compareVersions(name, currentVersion) <= 0) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {
            // A running installer or antivirus lock is left for next launch.
          }
        }
      }
    } catch (_) {
      // Cleanup must never affect startup.
    }
  }

  @override
  Future<void> launch(String path) async {
    if (!File(path).existsSync()) {
      throw StateError('更新包不存在：$path');
    }
    await Process.start(path, const [
      '/SILENT',
      '/CLOSEAPPLICATIONS',
      '/RESTARTAPPLICATIONS',
    ], mode: ProcessStartMode.detached);
  }
}

Future<String> _sha256File(String path) async {
  final digest = await sha256.bind(File(path).openRead()).first;
  return digest.toString();
}
