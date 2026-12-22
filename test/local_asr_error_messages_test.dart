import 'dart:io';

import 'package:bilipure/core/asr/asr_error_messages.dart';
import 'package:bilipure/core/asr/local_asr_installer.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

DioException _dio({
  required RequestOptions options,
  int? statusCode,
  DioExceptionType type = DioExceptionType.badResponse,
  Object? error,
}) {
  return DioException(
    requestOptions: options,
    type: type,
    error: error,
    response: statusCode == null
        ? null
        : Response<void>(requestOptions: options, statusCode: statusCode),
    message:
        'DioException [bad response]: This exception was thrown because the response has a status code of $statusCode and RequestOptions.validateStatus was configured to throw for this status code. '
        'Read more about status codes at https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/$statusCode',
  );
}

void main() {
  final options = RequestOptions(path: 'https://kirami.example/asr-manifest.json');

  for (final status in [404]) {
    test('maps HTTP $status to the manifest-not-found hint', () {
      final message = AsrErrorMessages.forError(
        _dio(options: options, statusCode: status),
      );
      expect(message, AsrErrorMessages.manifestNotFound);
      expect(message, '插件清单暂未发布或路径失效（404），请稍后重试');
    });
  }

  for (final status in [500, 502, 503, 504]) {
    test('maps HTTP $status to the mirror-unavailable hint', () {
      final message = AsrErrorMessages.forError(
        _dio(options: options, statusCode: status),
      );
      expect(message, AsrErrorMessages.mirrorUnavailable);
      expect(message, '镜像服务器暂时不可用（HTTP 5xx），请稍后重试');
    });
  }

  for (final type in [
    DioExceptionType.connectionTimeout,
    DioExceptionType.sendTimeout,
    DioExceptionType.receiveTimeout,
    DioExceptionType.transformTimeout,
    DioExceptionType.connectionError,
    DioExceptionType.badCertificate,
  ]) {
    test('maps $type to the network hint', () {
      final message = AsrErrorMessages.forError(
        _dio(options: options, type: type),
      );
      expect(message, AsrErrorMessages.networkFailed);
      expect(message, '网络连接失败或被中断，请检查网络后重试');
    });
  }

  for (final underlying in <Object>[
    const SocketException('Connection reset by peer'),
    const HandshakeException('TLS handshake reset'),
    const HttpException('Connection closed'),
    OSError('reset', 10054),
  ]) {
    test('maps ${underlying.runtimeType} connection reset to network hint', () {
      final message = AsrErrorMessages.forError(
        DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          error: underlying,
          message: underlying.toString(),
        ),
      );
      expect(message, AsrErrorMessages.networkFailed);
    });
  }

  test('maps package checksum/corruption failures to the cleanup hint', () {
    for (final code in [
      'HASH_MISMATCH',
      'DOWNLOAD_SIZE_MISMATCH',
      'EXTRACT_FAILED',
      'EXTRACT_UNSAFE',
      'MISSING_FILES',
    ]) {
      expect(
        AsrErrorMessages.forError(
          AsrInstallException(code, 'raw English diagnostic'),
        ),
        AsrErrorMessages.packageInvalid,
      );
    }
  });

  test('unknown errors fall back to a generic Chinese hint', () {
    expect(
      AsrErrorMessages.forError(const FormatException('unexpected token')),
      AsrErrorMessages.unknown,
    );
    expect(
      AsrErrorMessages.forError(
        _dio(options: options, statusCode: 403),
      ),
      AsrErrorMessages.unknown,
    );
    expect(
      AsrErrorMessages.forError(
        DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          error: const FormatException('weird'),
          message: 'weird raw exception',
        ),
      ),
      AsrErrorMessages.unknown,
    );
  });

  test('all mapped messages stay short single-line Chinese without raw text', () {
    final outputs = [
      AsrErrorMessages.manifestNotFound,
      AsrErrorMessages.mirrorUnavailable,
      AsrErrorMessages.networkFailed,
      AsrErrorMessages.packageInvalid,
      AsrErrorMessages.unknown,
      AsrErrorMessages.brokenInstall,
      AsrErrorMessages.uninstallFailed,
      AsrErrorMessages.settingsSaveFailed,
      AsrErrorMessages.sanitizeUiMessage(
        _dio(options: options, statusCode: 404).toString(),
      ),
      AsrErrorMessages.sanitizeUiMessage(
        'DioException [bad response]: RequestOptions ... https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/404',
      ),
    ];
    for (final message in outputs) {
      expect(message, isNotEmpty);
      expect(message.contains('\n'), isFalse);
      expect(message.contains('DioException'), isFalse);
      expect(message.contains('RequestOptions'), isFalse);
      expect(message.contains('developer.mozilla.org'), isFalse);
      expect(message.contains('http://'), isFalse);
      expect(message.contains('https://'), isFalse);
    }
    expect(
      AsrErrorMessages.sanitizeUiMessage(AsrErrorMessages.manifestNotFound),
      AsrErrorMessages.manifestNotFound,
    );
    expect(
      AsrErrorMessages.sanitizeUiMessage('磁盘空间不足：安装约需 340.0 MB，当前可用 10.0 MB'),
      '磁盘空间不足：安装约需 340.0 MB，当前可用 10.0 MB',
    );
  });
}
