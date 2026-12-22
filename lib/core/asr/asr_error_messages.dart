import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import 'local_asr_installer.dart';

/// Central mapping from low-level plugin failures to short, single-line,
/// user-facing Chinese messages. Full exception text (including Dio request
/// options, status codes and documentation links) is logged by callers only.
abstract final class AsrErrorMessages {
  static const String manifestNotFound =
      '插件清单暂未发布或路径失效（404），请稍后重试';
  static const String mirrorUnavailable =
      '镜像服务器暂时不可用（HTTP 5xx），请稍后重试';
  static const String networkFailed = '网络连接失败或被中断，请检查网络后重试';
  static const String packageInvalid = '插件包校验失败，已自动清理，请重试下载';
  static const String unknown = '无法获取离线字幕插件，请稍后重试';
  static const String corruptedInstall = '插件文件不完整，请重新下载';

  /// Backwards-compatible alias used by older call sites/tests.
  static const String brokenInstall = corruptedInstall;
  static const String uninstallFailed = '卸载失败，请检查文件占用后重试';
  static const String settingsSaveFailed = '设置保存失败，请稍后重试';
  static const String profileUnavailable = '当前插件清单暂未提供该语音包，请稍后重试';

  static const Set<String> _packageFailureCodes = {
    'HASH_MISMATCH',
    'DOWNLOAD_SIZE_MISMATCH',
    'EXTRACT_FAILED',
    'EXTRACT_UNSAFE',
    'MISSING_FILES',
  };

  static const Set<String> _knownMessages = {
    manifestNotFound,
    mirrorUnavailable,
    networkFailed,
    packageInvalid,
    unknown,
    corruptedInstall,
    uninstallFailed,
    settingsSaveFailed,
    profileUnavailable,
  };

  static String _singleLine(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Maps any exception to the exact user-facing message required for the
  /// offline ASR plugin.
  static String forError(Object? error) {
    if (error == null) return unknown;
    if (error is AsrInstallException) {
      if (_packageFailureCodes.contains(error.code)) return packageInvalid;
      if (error.code == 'DISK_SPACE_INSUFFICIENT') {
        final message = _singleLine(error.message);
        return message.isEmpty ? unknown : message;
      }
      if (error.code == 'INSTALL_BROKEN') return corruptedInstall;
      if (error.code == 'PROFILE_NOT_AVAILABLE') return profileUnavailable;
      if (_knownMessages.contains(error.message)) return error.message;
      return unknown;
    }
    if (error is DioException) return _fromDio(error);
    return _fromUnderlying(error) ?? unknown;
  }

  static String? _fromUnderlying(Object error) {
    if (error is SocketException ||
        error is HandshakeException ||
        error is TlsException ||
        error is HttpException ||
        error is TimeoutException ||
        error is OSError) {
      return networkFailed;
    }
    if (error is DioException) return _fromDio(error);
    return null;
  }

  static String _fromDio(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) {
      if (status == 404) return manifestNotFound;
      if (status >= 500 && status <= 599) return mirrorUnavailable;
      return unknown;
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
      case DioExceptionType.connectionError:
      case DioExceptionType.badCertificate:
        return networkFailed;
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
        return unknown;
      case DioExceptionType.unknown:
        final underlying = error.error;
        if (underlying != null) {
          final mapped = _fromUnderlying(underlying);
          if (mapped != null) return mapped;
        }
        final text = (error.message ?? '').toLowerCase();
        if (text.contains('timeout') ||
            text.contains('timed out') ||
            text.contains('connection') ||
            text.contains('handshake') ||
            text.contains('tls') ||
            text.contains('ssl') ||
            text.contains('socket') ||
            text.contains('reset') ||
            text.contains('closed')) {
          return networkFailed;
        }
        return unknown;
    }
  }

  /// Defensive UI guard: never render raw low-level exception payloads even if
  /// an unexpected error string reaches a widget.
  static String sanitizeUiMessage(String? message) {
    final raw = _singleLine(message ?? '');
    if (raw.isEmpty) return unknown;
    if (_knownMessages.contains(raw)) return raw;
    final lower = raw.toLowerCase();
    if (raw.contains('DioException') ||
        raw.contains('RequestOptions') ||
        raw.contains('developer.mozilla.org') ||
        raw.contains('SocketException') ||
        raw.contains('HandshakeException') ||
        raw.contains('TlsException') ||
        raw.contains('HttpException') ||
        raw.contains('Exception:') ||
        raw.contains('http://') ||
        raw.contains('https://') ||
        lower.contains('bad response') ||
        lower.contains('status code')) {
      return unknown;
    }
    // Known actionable Chinese statuses (for example disk-space detail) are
    // short and single-line; English/raw diagnostics fall back to generic.
    if (raw.length <= 80 && RegExp(r'[\u4e00-\u9fff]').hasMatch(raw)) {
      return raw;
    }
    return unknown;
  }
}
