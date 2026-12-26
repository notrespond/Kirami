import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/constants/update_constants.dart';
import '../core/player/player_engine.dart';
import '../core/update/app_version.dart';
import '../core/update/update_service.dart';
import '../features/anime/engine/webview_sniff_resolver.dart';
import '../models/update_manifest.dart';
import 'app_providers.dart';
import 'app_settings_provider.dart';
import 'profile_preferences_provider.dart';

/// Overridden in `main()` with the version read from the executable resource.
final appVersionProvider = Provider<AppVersionInfo>(
  (ref) => const AppVersionInfo.unknown(),
);

final updateServiceProvider = Provider<UpdateService>((ref) {
  return BiliUpdateService(
    primaryUrl: UpdateConstants.primaryManifestUrl,
    fallbackUrl: UpdateConstants.fallbackManifestUrl,
  );
});

enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  error,
}

class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.installing = false,
    this.progress = 0,
    this.configured = false,
    this.ignored = false,
    this.canceled = false,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.etaSeconds,
    this.downloadSource = '',
    this.release,
    this.releases = const [],
    this.downloadedPath,
    this.error,
    this.errorKind,
    this.dismissed = false,
    this.notice,
    this.noticeRevision = 0,
  });

  final UpdatePhase phase;
  final bool installing;
  final double progress;
  final bool configured;
  final bool ignored;
  final bool canceled;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final int? etaSeconds;
  final String downloadSource;
  final UpdateRelease? release;
  final List<UpdateRelease> releases;
  final String? downloadedPath;
  final String? error;
  final UpdateErrorKind? errorKind;
  final bool dismissed;
  final String? notice;
  final int noticeRevision;

  bool get checking => phase == UpdatePhase.checking;
  bool get upToDate => phase == UpdatePhase.upToDate;
  bool get downloading => phase == UpdatePhase.downloading;
  bool get verifying => phase == UpdatePhase.verifying;
  bool get readyToInstall => phase == UpdatePhase.readyToInstall;
  bool get hasError => phase == UpdatePhase.error;

  /// True whenever a newer release is known (including download/ready phases).
  bool get available =>
      phase == UpdatePhase.available ||
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying ||
      phase == UpdatePhase.readyToInstall;

  UpdateState copyWith({
    UpdatePhase? phase,
    bool? installing,
    double? progress,
    bool? configured,
    bool? ignored,
    bool? canceled,
    int? receivedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    int? etaSeconds,
    bool clearEta = false,
    String? downloadSource,
    UpdateRelease? release,
    List<UpdateRelease>? releases,
    String? downloadedPath,
    bool clearDownloaded = false,
    String? error,
    bool clearError = false,
    UpdateErrorKind? errorKind,
    bool? dismissed,
    String? notice,
    int? noticeRevision,
  }) => UpdateState(
    phase: phase ?? this.phase,
    installing: installing ?? this.installing,
    progress: progress ?? this.progress,
    configured: configured ?? this.configured,
    ignored: ignored ?? this.ignored,
    canceled: canceled ?? this.canceled,
    receivedBytes: receivedBytes ?? this.receivedBytes,
    totalBytes: totalBytes ?? this.totalBytes,
    bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
    etaSeconds: clearEta ? null : (etaSeconds ?? this.etaSeconds),
    downloadSource: downloadSource ?? this.downloadSource,
    release: release ?? this.release,
    releases: releases ?? this.releases,
    downloadedPath: clearDownloaded
        ? null
        : (downloadedPath ?? this.downloadedPath),
    error: clearError ? null : (error ?? this.error),
    errorKind: clearError ? null : (errorKind ?? this.errorKind),
    dismissed: dismissed ?? this.dismissed,
    notice: notice ?? this.notice,
    noticeRevision: noticeRevision ?? this.noticeRevision,
  );
}

({UpdateErrorKind kind, String message}) classifyUpdateError(Object error) {
  if (error is UpdateException) {
    return (kind: error.kind, message: error.message);
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return (kind: UpdateErrorKind.networkTimeout, message: '网络超时，请稍后重试');
    }
    return (
      kind: UpdateErrorKind.downloadInterrupted,
      message: error.message?.isNotEmpty == true
          ? error.message!
          : '网络连接中断，请重试',
    );
  }
  if (error is FormatException) {
    final message = error.message;
    final kind = message.contains('HTTPS')
        ? UpdateErrorKind.insecureUrl
        : message.contains('SHA')
        ? UpdateErrorKind.hashMismatch
        : message.contains('清单') || message.contains('版本号')
        ? UpdateErrorKind.manifestNotFound
        : UpdateErrorKind.unknown;
    return (kind: kind, message: message);
  }
  if (error is StateError) {
    return (kind: UpdateErrorKind.unknown, message: error.message);
  }
  return (kind: UpdateErrorKind.unknown, message: '$error');
}

final updateProvider = NotifierProvider<UpdateController, UpdateState>(
  UpdateController.new,
);

class UpdateController extends Notifier<UpdateState> {
  CancelToken? _downloadCancel;
  bool _installing = false;
  int _checkRevision = 0;
  final _speed = _SpeedMeter();
  bool _fallbackNotified = false;

  @override
  UpdateState build() {
    final configured = ref.read(updateServiceProvider).configured;
    return UpdateState(configured: configured);
  }

  Future<void> check({bool silent = false, bool force = false}) async {
    if (_installing || state.downloading || state.verifying) return;
    if (state.checking && !force) return;
    final service = ref.read(updateServiceProvider);
    if (!service.configured) {
      if (!silent) {
        state = state.copyWith(
          configured: false,
          phase: UpdatePhase.error,
          error: '未配置更新源',
          errorKind: UpdateErrorKind.manifestNotFound,
        );
      }
      return;
    }
    final version = ref.read(appVersionProvider);
    if (!version.known) {
      if (!silent) {
        state = state.copyWith(
          configured: true,
          phase: UpdatePhase.error,
          error: '无法读取当前版本',
          errorKind: UpdateErrorKind.unknown,
        );
      }
      return;
    }
    final revision = ++_checkRevision;
    state = UpdateState(
      phase: UpdatePhase.checking,
      configured: true,
      release: force ? null : state.release,
      releases: force ? const [] : state.releases,
      ignored: false,
      dismissed: force ? false : state.dismissed,
    );
    try {
      final channel = ref.read(appSettingsProvider).updateChannel;
      final result = await service.check(
        channel: channel.name,
        currentVersion: version.version,
        currentBuildNumber: version.buildNumber,
      );
      if (!ref.mounted || revision != _checkRevision) return;
      final ignoredVersion = ref.read(appSettingsProvider).ignoredUpdateVersion;
      final ignored =
          ignoredVersion.isNotEmpty && result.release.version == ignoredVersion;
      if (result.available && !ignored) {
        state = UpdateState(
          phase: UpdatePhase.available,
          configured: true,
          release: result.release,
          releases: result.manifest.releases,
        );
        unawaited(
          service.cleanupStaleCache(currentVersion: version.version),
        );
        final cached = await service.cachedInstaller(result.release);
        if (!ref.mounted || revision != _checkRevision) return;
        if (cached != null) {
          state = state.copyWith(
            phase: UpdatePhase.readyToInstall,
            downloadedPath: cached,
            progress: 1,
            downloadSource: 'cache',
          );
        }
        return;
      }
      state = UpdateState(
        phase: UpdatePhase.upToDate,
        configured: true,
        ignored: ignored,
        dismissed: ignored,
        release: result.release,
        releases: result.manifest.releases,
      );
      unawaited(
        service.cleanupStaleCache(currentVersion: version.version),
      );
    } catch (error) {
      if (!ref.mounted || revision != _checkRevision) return;
      final classified = classifyUpdateError(error);
      state = state.copyWith(
        phase: UpdatePhase.error,
        error: classified.message,
        errorKind: classified.kind,
        ignored: false,
      );
    }
  }

  Future<void> download({bool preferFallback = false}) async {
    final release = state.release;
    if (release == null ||
        _installing ||
        state.downloading ||
        state.verifying ||
        state.readyToInstall) {
      return;
    }
    final token = _downloadCancel = CancelToken();
    _speed.reset();
    _fallbackNotified = false;
    state = state.copyWith(
      phase: UpdatePhase.downloading,
      progress: 0,
      receivedBytes: 0,
      totalBytes: release.fileSize,
      bytesPerSecond: 0,
      clearEta: true,
      downloadSource: '',
      clearError: true,
      clearDownloaded: true,
      canceled: false,
      dismissed: false,
    );
    try {
      final path = await ref
          .read(updateServiceProvider)
          .download(
            release,
            cancelToken: token,
            preferFallback: preferFallback,
            onSource: (source) {
              if (!ref.mounted) return;
              final fallback = source == 'fallback';
              state = state.copyWith(
                downloadSource: source,
                phase: state.verifying
                    ? UpdatePhase.downloading
                    : state.phase,
                notice: fallback && !_fallbackNotified
                    ? '主源不可用，已切换备用线路'
                    : null,
                noticeRevision: fallback && !_fallbackNotified
                    ? state.noticeRevision + 1
                    : state.noticeRevision,
              );
              if (fallback) _fallbackNotified = true;
            },
            onProgress: (progress) {
              if (!ref.mounted) return;
              state = state.copyWith(
                progress: progress.clamp(0.0, 1.0),
              );
            },
            onBytes: (received, total) {
              if (!ref.mounted) return;
              _speed.add(received);
              final speed = _speed.bytesPerSecond;
              final effectiveTotal = total > 0 ? total : release.fileSize;
              final eta = speed > 0 && effectiveTotal > received
                  ? ((effectiveTotal - received) / speed).round()
                  : null;
              state = state.copyWith(
                receivedBytes: received,
                totalBytes: effectiveTotal,
                bytesPerSecond: speed,
                etaSeconds: eta,
                clearEta: eta == null,
              );
            },
            onVerifying: () {
              if (!ref.mounted) return;
              state = state.copyWith(
                phase: UpdatePhase.verifying,
                progress: 1,
                bytesPerSecond: 0,
                clearEta: true,
              );
            },
          );
      if (!ref.mounted) return;
      state = state.copyWith(
        phase: UpdatePhase.readyToInstall,
        progress: 1,
        downloadedPath: path,
        bytesPerSecond: 0,
        clearEta: true,
        downloadSource:
            state.downloadSource.isEmpty ? 'cache' : state.downloadSource,
        clearError: true,
      );
    } on DioException catch (error) {
      if (!ref.mounted) return;
      final canceled =
          error.type == DioExceptionType.cancel || token.isCancelled;
      if (canceled) {
        state = state.copyWith(
          phase: UpdatePhase.available,
          canceled: true,
          progress: 0,
          bytesPerSecond: 0,
          clearEta: true,
          downloadSource: '',
          clearDownloaded: true,
          clearError: true,
        );
      } else {
        final classified = classifyUpdateError(error);
        state = state.copyWith(
          phase: UpdatePhase.error,
          error: classified.message,
          errorKind: classified.kind,
          progress: 0,
          bytesPerSecond: 0,
          clearEta: true,
          clearDownloaded: true,
        );
      }
    } catch (error) {
      if (!ref.mounted) return;
      final classified = classifyUpdateError(error);
      state = state.copyWith(
        phase: UpdatePhase.error,
        error: classified.message,
        errorKind: classified.kind,
        progress: 0,
        bytesPerSecond: 0,
        clearEta: true,
        clearDownloaded: true,
      );
    } finally {
      if (identical(_downloadCancel, token)) _downloadCancel = null;
    }
  }

  void cancelDownload() {
    _downloadCancel?.cancel('用户取消下载');
    if (!state.downloading && !state.verifying) return;
    state = state.copyWith(
      phase: UpdatePhase.available,
      canceled: true,
      progress: 0,
      bytesPerSecond: 0,
      clearEta: true,
      downloadSource: '',
      clearDownloaded: true,
      clearError: true,
    );
  }

  Future<void> restoreCachedInstaller() async {
    final release = state.release;
    if (release == null ||
        _installing ||
        state.downloading ||
        state.verifying ||
        state.readyToInstall) {
      return;
    }
    final cached = await ref
        .read(updateServiceProvider)
        .cachedInstaller(release);
    if (!ref.mounted || cached == null) return;
    state = state.copyWith(
      phase: UpdatePhase.readyToInstall,
      downloadedPath: cached,
      progress: 1,
      downloadSource: 'cache',
    );
  }

  Future<void> ignoreCurrentVersion() async {
    final release = state.release;
    if (release == null || release.version.isEmpty) return;
    await ref
        .read(appSettingsProvider.notifier)
        .setIgnoredUpdateVersion(release.version);
    state = state.copyWith(
      phase: UpdatePhase.upToDate,
      ignored: true,
      dismissed: true,
    );
  }

  Future<void> clearIgnoredVersion() async {
    await ref.read(appSettingsProvider.notifier).setIgnoredUpdateVersion('');
    state = state.copyWith(ignored: false, dismissed: false);
  }

  Future<void> _verifyInstallerBeforeLaunch(String path) async {
    final release = state.release;
    if (release == null) {
      throw UpdateException(
        UpdateErrorKind.hashMismatch,
        '缺少更新版本校验信息，请重新检查更新',
      );
    }
    final expectedRoot = p.normalize(
      p.absolute(p.join(Directory.systemTemp.path, 'KiramiUpdate')),
    );
    final resolvedPath = p.normalize(p.absolute(path));
    if (!p.isWithin(expectedRoot, resolvedPath)) {
      throw UpdateException(
        UpdateErrorKind.hashMismatch,
        '更新包路径异常，已拒绝执行',
      );
    }
    final file = File(resolvedPath);
    if (!await file.exists()) {
      throw UpdateException(
        UpdateErrorKind.downloadInterrupted,
        '更新包不存在或已被清理，请重新下载',
      );
    }
    if (release.fileSize > 0 && await file.length() != release.fileSize) {
      try {
        await file.delete();
      } catch (_) {}
      throw UpdateException(
        UpdateErrorKind.hashMismatch,
        '更新包大小校验未通过，已删除异常文件，请重新下载',
      );
    }
    final expectedHash = release.sha256.trim().toLowerCase();
    if (expectedHash.isNotEmpty) {
      final actual = (await sha256.bind(file.openRead()).first).toString();
      if (actual.toLowerCase() != expectedHash) {
        try {
          await file.delete();
        } catch (_) {}
        throw UpdateException(
          UpdateErrorKind.hashMismatch,
          '更新包校验和不一致，已拒绝安装，请重新下载',
        );
      }
    }
  }

  /// Releases the shared libmpv engine and hidden WebView2 sniffer, flushes
  /// queued config writes, then hands off to the installer and exits.
  Future<void> installDownloaded() async {
    final path = state.downloadedPath;
    if (path == null || _installing) return;
    _installing = true;
    state = state.copyWith(installing: true, clearError: true);
    try {
      await _verifyInstallerBeforeLaunch(path);
      await ref.read(appSettingsProvider.notifier).flush();
      await ref.read(profilePreferencesProvider.notifier).flush();
      await PlayerEngine.release();
      WebViewSniffResolver.disposeSharedEngine();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await ref.read(updateServiceProvider).launch(path);
      ref.read(desktopWindowProvider).close();
    } catch (error) {
      _installing = false;
      final classified = classifyUpdateError(error);
      state = state.copyWith(
        installing: false,
        phase: UpdatePhase.readyToInstall,
        error: classified.message,
        errorKind: classified.kind,
      );
    }
  }

  void dismiss() => state = state.copyWith(dismissed: true);

  void clearError() => state = state.copyWith(clearError: true);
}

class _SpeedMeter {
  final _samples = <(DateTime, int)>[];
  double _bytesPerSecond = 0;

  void reset() {
    _samples.clear();
    _bytesPerSecond = 0;
  }

  void add(int received) {
    final now = DateTime.now();
    if (_samples.isNotEmpty &&
        now.difference(_samples.last.$1).inMilliseconds < 180) {
      _samples[_samples.length - 1] = (now, received);
    } else {
      _samples.add((now, received));
      if (_samples.length > 6) _samples.removeAt(0);
    }
    if (_samples.length < 2) return;
    final seconds =
        _samples.last.$1.difference(_samples.first.$1).inMicroseconds /
        1000000;
    if (seconds <= 0) return;
    final bytes = _samples.last.$2 - _samples.first.$2;
    if (bytes < 0) return;
    _bytesPerSecond = bytes / seconds;
  }

  double get bytesPerSecond => _bytesPerSecond;
}
