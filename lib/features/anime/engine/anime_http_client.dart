import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:flutter/foundation.dart' show debugPrint;

class AnimeHttpResponse {
  const AnimeHttpResponse({
    required this.text,
    required this.uri,
    required this.headers,
    this.statusCode = 200,
  });

  final String text;
  final Uri uri;
  final Map<String, String> headers;
  final int statusCode;
}

enum AnimeHttpErrorKind { timeout, httpStatus, tls, network, cancelled, other }

class AnimeHttpException implements Exception {
  const AnimeHttpException(
    this.message, {
    this.statusCode,
    this.retryable = false,
    this.kind = AnimeHttpErrorKind.other,
  });

  final String message;
  final int? statusCode;

  /// True for transport timeouts, connection errors and HTTP 5xx/429. The
  /// caller may retry an idempotent request when this is set.
  final bool retryable;
  final AnimeHttpErrorKind kind;

  @override
  String toString() => message;
}

/// HTTP client for third-party rule sites. It deliberately has no Bilibili
/// cookies or Bilibili referer, and never decodes with the wrong charset.
///
/// Sources declare `verifySsl` from `sources.json`. The client keeps one Dio /
/// `HttpClient` pool per verification mode so a source with a broken
/// certificate chain only relaxes TLS for its own requests; other sources keep
/// strict verification and their own keep-alive pool.
class AnimeHttpClient {
  AnimeHttpClient({Dio? dio}) : _overrideDio = dio;

  final Dio? _overrideDio;
  final Map<bool, Dio> _dios = {};

  Dio _dioFor(bool verifySsl) {
    final override = _overrideDio;
    if (override != null) return override;
    return _dios.putIfAbsent(verifySsl, () => _createDio(verifySsl: verifySsl));
  }

  static Dio _createDio({required bool verifySsl}) {
    // One keep-alive pool per verification mode. The provider shares a single
    // AnimeHttpClient across parsing, so repeated requests to the same source
    // reuse TLS connections instead of reconnecting.
    final httpClient = HttpClient()
      ..maxConnectionsPerHost = 6
      ..idleTimeout = const Duration(seconds: 20)
      ..connectionTimeout = const Duration(seconds: 10);
    if (!verifySsl) {
      httpClient.badCertificateCallback = (certificate, host, port) => true;
    }
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
        responseType: ResponseType.bytes,
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => httpClient,
    );
    return dio;
  }

  static const _defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/142.0.0.0 Safari/537.36';

  static const _maxBytes = 5 * 1024 * 1024;

  Future<AnimeHttpResponse> get(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 10),
    bool allowNotModified = false,
    int retries = 0,
    bool verifySsl = true,
  }) => _request(
    url,
    method: 'GET',
    headers: headers,
    cancelToken: cancelToken,
    timeout: timeout,
    allowNotModified: allowNotModified,
    retries: retries,
    verifySsl: verifySsl,
  );

  Future<AnimeHttpResponse> head(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 3),
    bool verifySsl = true,
  }) => _request(
    url,
    method: 'HEAD',
    headers: headers,
    cancelToken: cancelToken,
    timeout: timeout,
    verifySsl: verifySsl,
  );

  Future<AnimeHttpResponse> postForm(
    String url, {
    required Map<String, Object?> data,
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 10),
    bool allowNotModified = false,
    bool verifySsl = true,
  }) => _request(
    url,
    method: 'POST',
    data: data,
    contentType: Headers.formUrlEncodedContentType,
    headers: headers,
    cancelToken: cancelToken,
    timeout: timeout,
    allowNotModified: allowNotModified,
    verifySsl: verifySsl,
  );

  Future<AnimeHttpResponse> postJson(
    String url, {
    required Object? data,
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 10),
    bool allowNotModified = false,
    bool verifySsl = true,
  }) => _request(
    url,
    method: 'POST',
    data: data,
    contentType: Headers.jsonContentType,
    headers: headers,
    cancelToken: cancelToken,
    timeout: timeout,
    allowNotModified: allowNotModified,
    verifySsl: verifySsl,
  );

  Future<AnimeHttpResponse> _request(
    String url, {
    required String method,
    Object? data,
    String? contentType,
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    required Duration timeout,
    bool allowNotModified = false,
    int retries = 0,
    bool verifySsl = true,
  }) async {
    var attempt = 0;
    while (true) {
      try {
        return await _requestOnce(
          url,
          method: method,
          data: data,
          contentType: contentType,
          headers: headers,
          cancelToken: cancelToken,
          timeout: timeout,
          allowNotModified: allowNotModified,
          verifySsl: verifySsl,
        );
      } on AnimeHttpException catch (error) {
        if (!error.retryable ||
            attempt >= retries ||
            (cancelToken?.isCancelled ?? false)) {
          rethrow;
        }
        attempt++;
        await Future<void>.delayed(Duration(milliseconds: 200 * attempt));
        if (cancelToken?.isCancelled ?? false) {
          throw const AnimeHttpException(
            '请求已取消',
            kind: AnimeHttpErrorKind.cancelled,
          );
        }
      }
    }
  }

  Future<AnimeHttpResponse> _requestOnce(
    String url, {
    required String method,
    Object? data,
    String? contentType,
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    required Duration timeout,
    bool allowNotModified = false,
    bool verifySsl = true,
  }) async {
    // A per-attempt token lets a timeout cancel only this attempt; an outer
    // cancellation still propagates immediately.
    final token = CancelToken();
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        throw const AnimeHttpException(
          '请求已取消',
          kind: AnimeHttpErrorKind.cancelled,
        );
      }
      cancelToken.whenCancel.then((_) {
        if (!token.isCancelled) token.cancel('cancel');
      });
    }
    try {
      final response = await _dioFor(verifySsl)
          .request<List<int>>(
            url,
            data: data,
            cancelToken: token,
            options: Options(
              method: method,
              responseType: ResponseType.bytes,
              contentType: contentType,
              // Dio 默认把 304 当成错误抛出；条件请求需要显式放行。
              validateStatus: (status) =>
                  status != null &&
                  ((status >= 200 && status < 300) || status == 304),
              headers: {
                'User-Agent': _defaultUserAgent,
                'Accept': 'text/html,application/json,*/*',
                ...headers,
              },
            ),
          )
          .timeout(
            timeout,
            onTimeout: () {
              debugPrint(
                '[anime-http] $method $url timeout=${timeout.inSeconds}s '
                'cancelled=${cancelToken?.isCancelled ?? false}',
              );
              token.cancel('timeout');
              throw const AnimeHttpException(
                '请求超时',
                retryable: true,
                kind: AnimeHttpErrorKind.timeout,
              );
            },
          );
      final status = response.statusCode ?? 0;
      if (status == 304 && allowNotModified) {
        // 304 没有响应体，不读取也不校验 data。
        return AnimeHttpResponse(
          text: '',
          uri: response.realUri,
          headers: _normalizeHeaders(response.headers),
          statusCode: 304,
        );
      }
      if (status < 200 || status >= 300) {
        debugPrint('[anime-http] $method $url status=$status');
        throw AnimeHttpException(
          '站点返回 HTTP $status',
          statusCode: status,
          retryable: status >= 500 || status == 429,
          kind: AnimeHttpErrorKind.httpStatus,
        );
      }
      final bytes = response.data;
      if (bytes == null) {
        if (method == 'HEAD') {
          return AnimeHttpResponse(
            text: '',
            uri: response.realUri,
            headers: _normalizeHeaders(response.headers),
            statusCode: status,
          );
        }
        debugPrint('[anime-http] $method $url empty response');
        throw const AnimeHttpException('响应为空');
      }
      if (bytes.length > _maxBytes) {
        debugPrint('[anime-http] $method $url body=${bytes.length} too large');
        throw const AnimeHttpException('响应体过大');
      }
      final responseHeaders = _normalizeHeaders(response.headers);
      final text = decodeResponseBytes(
        Uint8List.fromList(bytes),
        contentTypeHeader: responseHeaders[Headers.contentTypeHeader],
      );
      return AnimeHttpResponse(
        text: text,
        uri: response.realUri,
        headers: responseHeaders,
      );
    } on AnimeHttpException {
      rethrow;
    } on DioException catch (error) {
      final cancelled = cancelToken?.isCancelled ?? false;
      debugPrint(
        '[anime-http] $method $url type=${error.type.name} '
        'status=${error.response?.statusCode} cancelled=$cancelled '
        'message=${error.message} error=$error',
      );
      if (error.type == DioExceptionType.cancel) {
        throw AnimeHttpException(
          cancelled ? '请求已取消' : '请求超时',
          retryable: !cancelled,
          kind: cancelled
              ? AnimeHttpErrorKind.cancelled
              : AnimeHttpErrorKind.timeout,
        );
      }
      final statusCode = error.response?.statusCode;
      if (statusCode != null) {
        throw AnimeHttpException(
          '站点返回 HTTP $statusCode',
          statusCode: statusCode,
          retryable: statusCode >= 500 || statusCode == 429,
          kind: AnimeHttpErrorKind.httpStatus,
        );
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        throw const AnimeHttpException(
          '请求超时',
          retryable: true,
          kind: AnimeHttpErrorKind.timeout,
        );
      }
      final underlying = error.error;
      if (error.type == DioExceptionType.badCertificate ||
          underlying is HandshakeException ||
          underlying is TlsException) {
        throw AnimeHttpException(
          'TLS 握手/证书失败',
          retryable: error.type != DioExceptionType.badCertificate,
          kind: AnimeHttpErrorKind.tls,
        );
      }
      throw const AnimeHttpException(
        '网络请求失败',
        retryable: true,
        kind: AnimeHttpErrorKind.network,
      );
    }
  }
}

Map<String, String> _normalizeHeaders(Headers headers) => {
  for (final entry in headers.map.entries)
    if (entry.value.isNotEmpty) entry.key.toLowerCase(): entry.value.first,
};

/// Decodes HTML/JSON bytes using BOM, Content-Type, meta charset, then UTF-8
/// with a GBK/Big5 fallback. GB18030 four-byte extensions are not covered.
String decodeResponseBytes(
  Uint8List bytes, {
  String? contentTypeHeader,
  String? htmlHint,
}) {
  if (bytes.isEmpty) return '';
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  var charset = _charsetFromContentType(contentTypeHeader);
  final head =
      htmlHint ??
      latin1.decode(
        bytes.sublist(0, bytes.length < 4096 ? bytes.length : 4096),
      );
  charset ??= _charsetFromHtml(head);
  charset = charset?.toLowerCase();
  if (charset == 'gbk' ||
      charset == 'gb2312' ||
      charset == 'gb18030' ||
      charset == 'x-gbk') {
    return const GbkCodec(allowInvalid: true).decode(bytes);
  }
  if (charset == 'big5' || charset == 'big5-hkscs') {
    return const Big5Codec(allowInvalid: true).decode(bytes);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    // Chinese rule sites occasionally omit the charset entirely.
    return const GbkCodec(allowInvalid: true).decode(bytes);
  }
}

String? _charsetFromContentType(String? value) {
  if (value == null) return null;
  final match = RegExp(
    r'''charset\s*=\s*["']?([^\s;"']+)''',
    caseSensitive: false,
  ).firstMatch(value);
  return match?.group(1);
}

String? _charsetFromHtml(String head) {
  final match = RegExp(
    r'''<meta[^>]+charset\s*=\s*["']?([^\s;"'/>]+)''',
    caseSensitive: false,
  ).firstMatch(head);
  return match?.group(1);
}
